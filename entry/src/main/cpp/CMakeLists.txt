cmake_minimum_required(VERSION 3.5.0)
project(downplaymux)

add_library(downplaymux SHARED napi_init.cpp)

target_link_libraries(downplaymux PUBLIC
    libace_napi.z.so
    libnative_media_avsource.so
    libnative_media_avdemuxer.so
    libnative_media_avmuxer.so
    libnative_media_core.so
    libnative_media_codecbase.so)
