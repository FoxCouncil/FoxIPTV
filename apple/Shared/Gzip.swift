// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum GzipError: LocalizedError
{
    case damaged

    var errorDescription: String?
    {
        return "The archive entry was compressed using an unsupported compression method."
    }
}

enum Gzip
{
    private static let extraField: UInt8 = 0x04

    private static let fileName: UInt8 = 0x08

    private static let comment: UInt8 = 0x10

    private static let headerChecksum: UInt8 = 0x02

    private static let headerLength = 10

    private static let trailerLength = 8

    static func isGzip(_ data: Data) -> Bool
    {
        return data.count > 2 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b
    }

    static func inflate(_ data: Data) throws -> Data
    {
        let bytes = [UInt8](data)

        guard bytes.count >= headerLength + trailerLength, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else
        {
            throw GzipError.damaged
        }

        let flags = bytes[3]
        var offset = headerLength

        if flags & extraField != 0
        {
            guard offset + 2 <= bytes.count else
            {
                throw GzipError.damaged
            }

            offset += 2 + Int(bytes[offset]) + Int(bytes[offset + 1]) << 8
        }

        if flags & fileName != 0
        {
            offset = afterText(bytes, offset)
        }

        if flags & comment != 0
        {
            offset = afterText(bytes, offset)
        }

        if flags & headerChecksum != 0
        {
            offset += 2
        }

        guard offset < bytes.count - trailerLength else
        {
            throw GzipError.damaged
        }

        let packed = Data(bytes[offset ..< bytes.count - trailerLength])

        return try (packed as NSData).decompressed(using: .zlib) as Data
    }

    private static func afterText(_ bytes: [UInt8], _ start: Int) -> Int
    {
        var offset = start

        while offset < bytes.count && bytes[offset] != 0
        {
            offset += 1
        }

        return offset + 1
    }
}
