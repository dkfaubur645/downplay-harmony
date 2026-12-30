// Stream-copies one video track file and one audio track file into a single MP4.
// No decoding or re-encoding happens here: samples move from AVDemuxer to AVMuxer untouched.
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <string>

#include "multimedia/player_framework/native_avbuffer.h"
#include "multimedia/player_framework/native_avbuffer_info.h"
#include "multimedia/player_framework/native_avcodec_base.h"
#include "multimedia/player_framework/native_avdemuxer.h"
#include "multimedia/player_framework/native_averrors.h"
#include "multimedia/player_framework/native_avformat.h"
#include "multimedia/player_framework/native_avmuxer.h"
#include "multimedia/player_framework/native_avsource.h"
#include "napi/native_api.h"

namespace {

constexpr int32_t VIDEO_BUFFER_BYTES = 32 * 1024 * 1024;
constexpr int32_t AUDIO_BUFFER_BYTES = 4 * 1024 * 1024;
constexpr int32_t MAX_SAMPLE_BUFFER_BYTES = 128 * 1024 * 1024;

struct RemuxResult {
    bool ok = false;
    std::string error;
    std::string videoMime;
    std::string audioMime;
    int64_t videoFrames = 0;
    int64_t audioFrames = 0;
    int64_t durationUs = 0;
};

struct Track {
    uint32_t in = 0;
    int32_t out = 0;
    OH_AVBuffer *buffer = nullptr;
    bool pending = false;
    bool eof = false;
    int64_t frames = 0;
    std::string mime;
};

int64_t sizeOf(int fd) {
    struct stat info {};
    if (fstat(fd, &info) != 0) {
        return -1;
    }
    return info.st_size;
}

// Reads the next sample of one track into its buffer. An empty end-of-stream sample ends the track.
bool readNext(Track &track, OH_AVDemuxer *demuxer, std::string &error) {
    while (!track.eof) {
        OH_AVErrCode code = OH_AVDemuxer_ReadSampleBuffer(demuxer, track.in, track.buffer);
        if (code == AV_ERR_NO_MEMORY) {
            const int32_t capacity = OH_AVBuffer_GetCapacity(track.buffer);
            if (capacity <= 0 || capacity >= MAX_SAMPLE_BUFFER_BYTES) {
                error = "sample buffer exceeds maximum size";
                return false;
            }
            const int32_t nextCapacity = capacity > MAX_SAMPLE_BUFFER_BYTES / 4
                ? MAX_SAMPLE_BUFFER_BYTES : capacity * 4;
            OH_AVBuffer_Destroy(track.buffer);
            track.buffer = OH_AVBuffer_Create(nextCapacity);
            if (track.buffer == nullptr) {
                error = "cannot allocate a larger sample buffer";
                return false;
            }
            continue;
        }
        if (code != AV_ERR_OK) {
            error = "cannot read a sample from track " + std::to_string(track.in) + " (code " + std::to_string(code) + ")";
            return false;
        }
        OH_AVCodecBufferAttr attr {};
        if (OH_AVBuffer_GetBufferAttr(track.buffer, &attr) != AV_ERR_OK) {
            error = "cannot read the sample attributes";
            return false;
        }
        if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
            track.eof = true;
            if (attr.size <= 0) {
                track.pending = false;
                return true;
            }
        }
        track.pending = true;
        return true;
    }
    return true;
}

bool findTrack(OH_AVSource *source, int32_t wanted, uint32_t &index, std::string &mime, std::string &error) {
    OH_AVFormat *format = OH_AVSource_GetSourceFormat(source);
    if (format == nullptr) {
        error = "cannot read the source format";
        return false;
    }
    int32_t count = 0;
    const bool counted = OH_AVFormat_GetIntValue(format, OH_MD_KEY_TRACK_COUNT, &count);
    OH_AVFormat_Destroy(format);
    if (!counted || count <= 0) {
        error = "the source has no tracks";
        return false;
    }
    for (int32_t i = 0; i < count; i++) {
        OH_AVFormat *trackFormat = OH_AVSource_GetTrackFormat(source, static_cast<uint32_t>(i));
        if (trackFormat == nullptr) {
            continue;
        }
        int32_t type = -1;
        OH_AVFormat_GetIntValue(trackFormat, OH_MD_KEY_TRACK_TYPE, &type);
        const char *name = nullptr;
        OH_AVFormat_GetStringValue(trackFormat, OH_MD_KEY_CODEC_MIME, &name);
        if (type == wanted) {
            index = static_cast<uint32_t>(i);
            mime = name != nullptr ? name : "";
            OH_AVFormat_Destroy(trackFormat);
            return true;
        }
        OH_AVFormat_Destroy(trackFormat);
    }
    error = wanted == MEDIA_TYPE_VID ? "no video track in the file" : "no audio track in the file";
    return false;
}

bool addTrack(OH_AVSource *source, OH_AVDemuxer *demuxer, OH_AVMuxer *muxer, Track &track, std::string &error) {
    OH_AVFormat *format = OH_AVSource_GetTrackFormat(source, track.in);
    if (format == nullptr) {
        error = "cannot read the track format";
        return false;
    }
    const OH_AVErrCode added = OH_AVMuxer_AddTrack(muxer, &track.out, format);
    OH_AVFormat_Destroy(format);
    if (added != AV_ERR_OK) {
        error = "cannot add a track to the output (code " + std::to_string(added) + ")";
        return false;
    }
    if (OH_AVDemuxer_SelectTrackByID(demuxer, track.in) != AV_ERR_OK) {
        error = "cannot select the track for reading";
        return false;
    }
    return true;
}

RemuxResult remux(const std::string &videoPath, const std::string &audioPath, const std::string &outputPath) {
    RemuxResult result;
    const int videoFd = open(videoPath.c_str(), O_RDONLY);
    const int audioFd = open(audioPath.c_str(), O_RDONLY);
    const int outputFd = open(outputPath.c_str(), O_RDWR | O_CREAT | O_TRUNC, 0644);
    OH_AVSource *videoSource = nullptr;
    OH_AVSource *audioSource = nullptr;
    OH_AVDemuxer *videoDemuxer = nullptr;
    OH_AVDemuxer *audioDemuxer = nullptr;
    OH_AVMuxer *muxer = nullptr;
    Track video;
    Track audio;

    do {
        if (videoFd < 0 || audioFd < 0 || outputFd < 0) {
            result.error = "cannot open the input or output file";
            break;
        }
        const int64_t videoSize = sizeOf(videoFd);
        const int64_t audioSize = sizeOf(audioFd);
        if (videoSize <= 0 || audioSize <= 0) {
            result.error = "an input track file is empty";
            break;
        }
        videoSource = OH_AVSource_CreateWithFD(videoFd, 0, videoSize);
        audioSource = OH_AVSource_CreateWithFD(audioFd, 0, audioSize);
        if (videoSource == nullptr || audioSource == nullptr) {
            result.error = "the media stack cannot open a track file";
            break;
        }
        videoDemuxer = OH_AVDemuxer_CreateWithSource(videoSource);
        audioDemuxer = OH_AVDemuxer_CreateWithSource(audioSource);
        if (videoDemuxer == nullptr || audioDemuxer == nullptr) {
            result.error = "cannot create a demuxer";
            break;
        }
        if (!findTrack(videoSource, MEDIA_TYPE_VID, video.in, video.mime, result.error) ||
            !findTrack(audioSource, MEDIA_TYPE_AUD, audio.in, audio.mime, result.error)) {
            break;
        }
        OH_AVFormat *sourceFormat = OH_AVSource_GetSourceFormat(videoSource);
        if (sourceFormat != nullptr) {
            OH_AVFormat_GetLongValue(sourceFormat, OH_MD_KEY_DURATION, &result.durationUs);
            OH_AVFormat_Destroy(sourceFormat);
        }
        muxer = OH_AVMuxer_Create(outputFd, AV_OUTPUT_FORMAT_MPEG_4);
        if (muxer == nullptr) {
            result.error = "cannot create the output muxer";
            break;
        }
        if (!addTrack(videoSource, videoDemuxer, muxer, video, result.error) ||
            !addTrack(audioSource, audioDemuxer, muxer, audio, result.error)) {
            break;
        }
        video.buffer = OH_AVBuffer_Create(VIDEO_BUFFER_BYTES);
        audio.buffer = OH_AVBuffer_Create(AUDIO_BUFFER_BYTES);
        if (video.buffer == nullptr || audio.buffer == nullptr) {
            result.error = "cannot allocate the sample buffers";
            break;
        }
        if (OH_AVMuxer_Start(muxer) != AV_ERR_OK) {
            result.error = "cannot start the output muxer";
            break;
        }
        if (!readNext(video, videoDemuxer, result.error) || !readNext(audio, audioDemuxer, result.error)) {
            break;
        }
        bool writing = true;
        while (writing) {
            Track *next = nullptr;
            if (video.pending && audio.pending) {
                OH_AVCodecBufferAttr videoAttr {};
                OH_AVCodecBufferAttr audioAttr {};
                OH_AVBuffer_GetBufferAttr(video.buffer, &videoAttr);
                OH_AVBuffer_GetBufferAttr(audio.buffer, &audioAttr);
                next = audioAttr.pts < videoAttr.pts ? &audio : &video;
            } else if (video.pending) {
                next = &video;
            } else if (audio.pending) {
                next = &audio;
            } else {
                break;
            }
            const OH_AVErrCode written = OH_AVMuxer_WriteSampleBuffer(muxer, static_cast<uint32_t>(next->out), next->buffer);
            if (written != AV_ERR_OK) {
                result.error = "cannot write a sample (code " + std::to_string(written) + ")";
                writing = false;
                break;
            }
            next->frames++;
            next->pending = false;
            if (next->eof) {
                continue;
            }
            if (!readNext(*next, next == &video ? videoDemuxer : audioDemuxer, result.error)) {
                writing = false;
            }
        }
        if (!writing) {
            break;
        }
        if (OH_AVMuxer_Stop(muxer) != AV_ERR_OK) {
            result.error = "cannot finish the output file";
            break;
        }
        result.videoFrames = video.frames;
        result.audioFrames = audio.frames;
        result.videoMime = video.mime;
        result.audioMime = audio.mime;
        result.ok = video.frames > 0 && audio.frames > 0;
        if (!result.ok) {
            result.error = "a track produced no samples";
        }
    } while (false);

    if (video.buffer != nullptr) {
        OH_AVBuffer_Destroy(video.buffer);
    }
    if (audio.buffer != nullptr) {
        OH_AVBuffer_Destroy(audio.buffer);
    }
    if (muxer != nullptr) {
        OH_AVMuxer_Destroy(muxer);
    }
    if (videoDemuxer != nullptr) {
        OH_AVDemuxer_Destroy(videoDemuxer);
    }
    if (audioDemuxer != nullptr) {
        OH_AVDemuxer_Destroy(audioDemuxer);
    }
    if (videoSource != nullptr) {
        OH_AVSource_Destroy(videoSource);
    }
    if (audioSource != nullptr) {
        OH_AVSource_Destroy(audioSource);
    }
    if (outputFd >= 0) {
        close(outputFd);
    }
    if (!result.ok && !outputPath.empty()) {
        unlink(outputPath.c_str());
    }
    if (videoFd >= 0) {
        close(videoFd);
    }
    if (audioFd >= 0) {
        close(audioFd);
    }
    return result;
}

struct Work {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string videoPath;
    std::string audioPath;
    std::string outputPath;
    RemuxResult result;
};

std::string readString(napi_env env, napi_value value) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return "";
    }
    std::string out(length, '\0');
    napi_get_value_string_utf8(env, value, &out[0], length + 1, &length);
    return out;
}

void setString(napi_env env, napi_value object, const char *name, const std::string &value) {
    napi_value field = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &field);
    napi_set_named_property(env, object, name, field);
}

void setNumber(napi_env env, napi_value object, const char *name, int64_t value) {
    napi_value field = nullptr;
    napi_create_int64(env, value, &field);
    napi_set_named_property(env, object, name, field);
}

void execute(napi_env, void *data) {
    Work *work = static_cast<Work *>(data);
    work->result = remux(work->videoPath, work->audioPath, work->outputPath);
}

void complete(napi_env env, napi_status, void *data) {
    Work *work = static_cast<Work *>(data);
    napi_value object = nullptr;
    napi_value ok = nullptr;
    napi_create_object(env, &object);
    napi_get_boolean(env, work->result.ok, &ok);
    napi_set_named_property(env, object, "ok", ok);
    setString(env, object, "error", work->result.error);
    setString(env, object, "videoMime", work->result.videoMime);
    setString(env, object, "audioMime", work->result.audioMime);
    setNumber(env, object, "videoFrames", work->result.videoFrames);
    setNumber(env, object, "audioFrames", work->result.audioFrames);
    setNumber(env, object, "durationUs", work->result.durationUs);
    napi_resolve_deferred(env, work->deferred, object);
    napi_delete_async_work(env, work->work);
    delete work;
}

napi_value remuxAsync(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        napi_throw_error(env, nullptr, "remux(videoPath, audioPath, outputPath) needs three paths");
        return nullptr;
    }
    Work *work = new Work();
    work->videoPath = readString(env, args[0]);
    work->audioPath = readString(env, args[1]);
    work->outputPath = readString(env, args[2]);
    napi_value promise = nullptr;
    napi_value name = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_create_string_utf8(env, "downplaymux.remux", NAPI_AUTO_LENGTH, &name);
    if (napi_create_async_work(env, nullptr, name, execute, complete, work, &work->work) != napi_ok ||
        napi_queue_async_work(env, work->work) != napi_ok) {
        napi_value message = nullptr;
        napi_value error = nullptr;
        napi_create_string_utf8(env, "cannot schedule the remux job", NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, work->deferred, error);
        if (work->work != nullptr) {
            napi_delete_async_work(env, work->work);
        }
        delete work;
    }
    return promise;
}

napi_value init(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] = {
        {"remux", nullptr, remuxAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}

napi_module downplayMuxModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = init,
    .nm_modname = "downplaymux",
    .nm_priv = nullptr,
    .reserved = {nullptr},
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterDownplayMuxModule(void) {
    napi_module_register(&downplayMuxModule);
}
