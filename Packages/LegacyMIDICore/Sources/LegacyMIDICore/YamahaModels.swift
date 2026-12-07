// YamahaModels.swift
// Must match kTestedModels in Shared/YamahaModels.h (checked by the tests).
//
// SPDX-License-Identifier: GPL-3.0-or-later

public enum YamahaModels {
    public static let vendorID = 0x0499

    /// Models confirmed working on real hardware: product ID -> name.
    public static let tested: [Int: String] = [
        0x1031: "DGX-205",
    ]
}
