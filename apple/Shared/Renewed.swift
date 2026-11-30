// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

actor Renewed<Value>
{
    private var fetch: Task<(Value, Date), Error>?

    private var generation = 0

    func value(_ make: @escaping () async throws -> (Value, Date)) async throws -> Value
    {
        while true
        {
            if fetch == nil
            {
                fetch = Task { try await make() }
                generation += 1
            }

            guard let held = fetch else
            {
                continue
            }

            let seen = generation

            do
            {
                let (value, renewAt) = try await held.value

                if Date() < renewAt
                {
                    return value
                }

                if generation == seen
                {
                    fetch = nil
                }
            }
            catch
            {
                if generation == seen
                {
                    fetch = nil
                }

                throw error
            }
        }
    }
}
