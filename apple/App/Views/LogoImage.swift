// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import SwiftUI

actor LogoStore
{
    static let shared = LogoStore()

    private static let blacklistName = "ibldata"

    private static let longestSide: CGFloat = 256

    private let held = NSCache<NSString, UIImage>()

    private var blacklist = Set(Storage.list(LogoStore.blacklistName))

    func image(_ address: URL) async -> UIImage?
    {
        let key = address.absoluteString

        if let image = held.object(forKey: key as NSString)
        {
            return image
        }

        if blacklist.contains(key)
        {
            return nil
        }

        let file = Web.cachePath.appendingPathComponent("idata\(key.md5).jpg")
        var contents = try? Data(contentsOf: file)

        if contents == nil
        {
            do
            {
                let fetched = try await Web.getBytes(key)

                try? fetched.write(to: file, options: .atomic)

                contents = fetched
            }
            catch WebError.status(let code) where code == 403 || code == 404
            {
                blacklist.insert(key)

                Storage.setList(LogoStore.blacklistName, Array(blacklist))

                Log.error("[Logos] Blacklisted Image Server: \(key)")

                return nil
            }
            catch
            {
                Log.error("[Logos] \(key): \(error.localizedDescription)")

                return nil
            }
        }

        guard let contents, let full = UIImage(data: contents) else
        {
            return nil
        }

        let scale = min(1, LogoStore.longestSide / max(full.size.width, full.size.height, 1))
        let image = scale < 1 ? await full.byPreparingThumbnail(ofSize: CGSize(width: full.size.width * scale, height: full.size.height * scale)) ?? full : full

        held.setObject(image, forKey: key as NSString)

        return image
    }
}

struct LogoImage: View
{
    let address: URL?

    @State private var image: UIImage?

    var body: some View
    {
        ZStack
        {
            if let image
            {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .task(id: address)
        {
            image = nil

            if let address
            {
                image = await LogoStore.shared.image(address)
            }
        }
    }
}

struct FlagImage: View
{
    #if os(tvOS)
    private static let box = CGSize(width: 56, height: 32)
    #else
    private static let box = CGSize(width: 28, height: 16)
    #endif

    let code: String

    var body: some View
    {
        if let image = FlagImage.fitted(code)
        {
            Image(uiImage: image)
        }
    }

    private static func fitted(_ code: String) -> UIImage?
    {
        guard let file = Countries.flagFile(code), let full = UIImage(contentsOfFile: file.path), full.size.width > 0, full.size.height > 0 else
        {
            return nil
        }

        let scale = min(box.width / full.size.width, box.height / full.size.height)
        let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)

        return UIGraphicsImageRenderer(size: size).image
        { _ in
            full.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
