# tools/hsu_probe/jni/Android.mk
LOCAL_PATH := $(call my-dir)

# 目标 Zygisk API 版本：Zygisk Next 1.4.5 的 loader 只回调 api_version 1..4
# （loader/src/injector/module.hpp 的 call_app switch），默认 4，可用 API_VERSION=5 覆盖。
API_VERSION ?= 4

include $(CLEAR_VARS)
LOCAL_MODULE := hsu_probe
LOCAL_SRC_FILES := probe.cpp
LOCAL_CFLAGS := -DZYGISK_API_VERSION=$(API_VERSION) -Wall -Wextra -Wno-unused-parameter
LOCAL_CPPFLAGS := -std=c++17 -fno-exceptions -fno-rtti -fno-threadsafe-statics
LOCAL_LDLIBS := -llog
# Android 15+ / 16KB page 设备要求；同时去掉 build-id 便于比对
LOCAL_LDFLAGS := -Wl,--build-id=none -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384
include $(BUILD_SHARED_LIBRARY)
