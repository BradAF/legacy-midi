// TestKit.h: a minimal test harness for the C++ unit tests (no external dependencies).
//
//   TEST(Suite, Name) { CHECK(x == 1); CHECK_EQ(a, b); }
//
// Every TEST registers itself; RunAllTests() runs them and prints one line per test.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <cstdio>
#include <functional>
#include <sstream>
#include <string>
#include <vector>

namespace testkit {

struct TestCase {
    const char* suite;
    const char* name;
    std::function<void()> body;
};

inline std::vector<TestCase>& Registry()
{
    static std::vector<TestCase> tests;
    return tests;
}

inline int& CurrentFailures()
{
    static int failures = 0;
    return failures;
}

struct Registrar {
    Registrar(const char* suite, const char* name, std::function<void()> body)
    {
        Registry().push_back({ suite, name, std::move(body) });
    }
};

template <typename T>
std::string Show(const T& value)
{
    std::ostringstream s;
    s << value;
    return s.str();
}
inline std::string Show(uint8_t v) { return Show((unsigned)v); }
inline std::string Show(bool v) { return v ? "true" : "false"; }
template <typename T>
std::string Show(const std::vector<T>& v)
{
    std::ostringstream s;
    s << "[" << std::hex;
    for (size_t i = 0; i < v.size(); ++i) s << (i ? " " : "") << (unsigned long long)v[i];
    s << "]";
    return s.str();
}

inline int RunAllTests()
{
    int failedTests = 0;
    for (const TestCase& t : Registry()) {
        CurrentFailures() = 0;
        t.body();
        std::printf("%s %s.%s\n", CurrentFailures() ? "✘" : "✔", t.suite, t.name);
        if (CurrentFailures()) ++failedTests;
    }
    std::printf("\n%zu tests, %d failed\n", Registry().size(), failedTests);
    return failedTests ? 1 : 0;
}

}  // namespace testkit

#define TESTKIT_CONCAT2(a, b) a##b
#define TESTKIT_CONCAT(a, b) TESTKIT_CONCAT2(a, b)

#define TEST(suite, name)                                                                     \
    static void TESTKIT_CONCAT(test_, TESTKIT_CONCAT(suite, TESTKIT_CONCAT(_, name)))();       \
    static testkit::Registrar TESTKIT_CONCAT(reg_, TESTKIT_CONCAT(suite, TESTKIT_CONCAT(_, name)))( \
        #suite, #name, TESTKIT_CONCAT(test_, TESTKIT_CONCAT(suite, TESTKIT_CONCAT(_, name))));  \
    static void TESTKIT_CONCAT(test_, TESTKIT_CONCAT(suite, TESTKIT_CONCAT(_, name)))()

#define CHECK(cond)                                                                           \
    do {                                                                                      \
        if (!(cond)) {                                                                        \
            std::printf("    %s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond);          \
            ++testkit::CurrentFailures();                                                     \
        }                                                                                     \
    } while (0)

#define CHECK_EQ(actual, expected)                                                            \
    do {                                                                                      \
        const auto& a_ = (actual);                                                            \
        const auto& e_ = (expected);                                                          \
        if (!(a_ == e_)) {                                                                    \
            std::printf("    %s:%d: %s == %s failed: got %s, expected %s\n", __FILE__, __LINE__, \
                        #actual, #expected, testkit::Show(a_).c_str(), testkit::Show(e_).c_str()); \
            ++testkit::CurrentFailures();                                                     \
        }                                                                                     \
    } while (0)
