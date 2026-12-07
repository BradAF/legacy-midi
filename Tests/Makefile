# C++ tests for the driver's shared code (Shared/). No driver, hardware or signing needed.
#
#   make -C Tests              build and run all three suites
#   make -C Tests unit         unit tests: each function with valid and invalid input
#   make -C Tests integration  fixture tests: real and synthetic devices and byte streams
#   make -C Tests fuzz         fuzz tests (FUZZ_ITERATIONS=200000 make -C Tests fuzz for a longer run)
#   make -C Tests clean
#
# Everything is built with AddressSanitizer and UndefinedBehaviorSanitizer.

CXX      ?= clang++
CXXFLAGS := -std=c++20 -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
BUILD    := build
SHARED   := ../Shared/LegacyMIDIProtocol.h ../Shared/YamahaModels.h
UNIT_SRC := $(wildcard Unit/*.cpp)

.PHONY: all test unit integration fuzz clean
all: test
test: unit integration fuzz

unit: $(BUILD)/UnitTests
	./$(BUILD)/UnitTests
integration: $(BUILD)/FixtureTests
	./$(BUILD)/FixtureTests Fixtures
fuzz: $(BUILD)/FuzzTests
	./$(BUILD)/FuzzTests

$(BUILD)/UnitTests: $(UNIT_SRC) Unit/TestKit.h $(SHARED) | $(BUILD)
	$(CXX) $(CXXFLAGS) $(UNIT_SRC) -o $@
$(BUILD)/FixtureTests: Integration/FixtureTests.cpp $(SHARED) | $(BUILD)
	$(CXX) $(CXXFLAGS) $< -o $@
$(BUILD)/FuzzTests: Fuzz/FuzzTests.cpp Unit/TestKit.h $(SHARED) | $(BUILD)
	$(CXX) $(CXXFLAGS) $< -o $@

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)
