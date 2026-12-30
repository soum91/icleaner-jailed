# Theos Makefile for the CLI front end only.
# The IPA app is built by scripts/build_ipa.sh (see the GitHub Actions workflow).
TARGET := iphone:clang:latest:15.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = icleaner-jailed
icleaner-jailed_FILES = src/cli_main.m src/CleanerEngine.m
icleaner-jailed_FRAMEWORKS = Foundation
icleaner-jailed_CFLAGS = -fobjc-arc -Wall

include $(THEOS_MAKE_PATH)/tool.mk
