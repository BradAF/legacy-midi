CXX ?= clang++
CXXFLAGS = -std=c++20 -Wall -Wextra -Werror -fsanitize=address,undefined -g

.PHONY: test clean
test: ProtocolTests
	./ProtocolTests

ProtocolTests: ProtocolTests.cpp ../Shared/LegacyMIDIProtocol.h
	$(CXX) $(CXXFLAGS) ProtocolTests.cpp -o $@

clean:
	rm -rf ProtocolTests ProtocolTests.dSYM
