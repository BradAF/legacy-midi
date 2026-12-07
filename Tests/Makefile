CXX ?= clang++
CXXFLAGS = -std=c++20 -Wall -Wextra -Werror -fsanitize=address,undefined -g

.PHONY: test clean
test: ProtocolTests VersionTests
	./ProtocolTests
	./VersionTests

ProtocolTests: ProtocolTests.cpp ../Shared/LegacyMIDIProtocol.h
	$(CXX) $(CXXFLAGS) ProtocolTests.cpp -o $@

# The update check's version comparison. Version.swift has no dependencies, so it builds alone.
VersionTests: VersionTests.swift ../App/Sources/Version.swift
	swiftc -O -parse-as-library ../App/Sources/Version.swift VersionTests.swift -o $@

clean:
	rm -rf ProtocolTests ProtocolTests.dSYM VersionTests
