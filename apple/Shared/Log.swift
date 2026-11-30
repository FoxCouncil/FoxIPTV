// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation
import os

final class BundleToken
{
}

enum Log
{
    private static let logger = Logger(subsystem: "com.foxcouncil.foxiptv", category: "FoxIPTV")

    static func error(_ message: String)
    {
        logger.error("\(message, privacy: .public)")
    }

    static func info(_ message: String)
    {
        logger.info("\(message, privacy: .public)")
    }

    static func debug(_ message: String)
    {
        logger.debug("\(message, privacy: .public)")
    }
}
