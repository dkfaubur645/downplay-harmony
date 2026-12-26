export interface RemuxResult {
  ok: boolean
  error: string
  videoMime: string
  audioMime: string
  videoFrames: number
  audioFrames: number
  durationUs: number
}

export const remux: (videoPath: string, audioPath: string, outputPath: string) => Promise<RemuxResult>
