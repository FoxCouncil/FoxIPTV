// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

struct Json
{
    let value: Any?

    static func parse(_ text: String) throws -> Json
    {
        return Json(value: try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]))
    }

    static func encoded(_ value: String) -> String
    {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else
        {
            return "\"\""
        }

        return String(decoding: data, as: UTF8.self)
    }

    subscript(key: String) -> Json
    {
        return Json(value: (value as? [String: Any])?[key])
    }

    subscript(index: Int) -> Json
    {
        guard let items = value as? [Any], index >= 0, index < items.count else
        {
            return Json(value: nil)
        }

        return Json(value: items[index])
    }

    var isNull: Bool
    {
        return value == nil || value is NSNull
    }

    var array: [Json]
    {
        return (value as? [Any] ?? []).map { Json(value: $0) }
    }

    var text: String?
    {
        if let string = value as? String
        {
            return string
        }

        if let number = value as? NSNumber
        {
            if CFGetTypeID(number) == CFBooleanGetTypeID()
            {
                return number.boolValue ? "True" : "False"
            }

            return number.stringValue
        }

        return nil
    }

    var integer: Int64?
    {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID()
        {
            return number.int64Value
        }

        if let string = value as? String
        {
            return Int64(string.trimmed)
        }

        return nil
    }

    var flag: Bool?
    {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
        {
            return number.boolValue
        }

        return nil
    }
}
