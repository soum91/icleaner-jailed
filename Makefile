TARGET := iphone:clang:latest:15.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = icleaner_lite
icleaner_lite_FILES = src/icleaner_lite.m
icleaner_lite_FRAMEWORKS = Foundation
icleaner_lite_CFLAGS = -fobjc-arc -Wall

include $(THEOS_MAKE_PATH)/tool.mk
