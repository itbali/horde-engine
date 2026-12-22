import UIKit

/// «Поделиться» (`skin.json` → `share`): картинка-карточка забега и системное окно отправки
enum ShareCard {
    struct Info {
        var game: String
        var wave: Int
        var kills: Int
        var className: String?
        /// Название и картинка оружия (`weapons/<icon>`)
        var weapons: [(title: String, icon: String)]
        /// Значок усиления (`ui_icons/<icon>`) и сколько раз взято
        var perks: [(icon: String, count: Int)]
    }

    static let size = CGSize(width: 1080, height: 1350)
    static let maxPerks = 14

    static var gameName: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? ""
    }

    static func render(_ info: Info) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            Skin.ink(0.08).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            // Обложка игры: во всю ширину сверху, книзу уходит в тень
            if let cover = AssetStore.image(subdirectory: "", Skin.current.loading.cover) {
                let scale = max(size.width / cover.size.width, 760 / cover.size.height)
                let fitted = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: size.width, height: 760))
                cover.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (760 - fitted.height) / 2, width: fitted.width, height: fitted.height))
                ctx.restoreGState()
                let colors = [Skin.ink(0.08, alpha: 0.15).cgColor, Skin.ink(0.08, alpha: 1).cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 250), end: CGPoint(x: 0, y: 760), options: [])
                }
            }
            // Имя — в затемнённой части: верх обложки бывает с нарисованным логотипом
            draw(info.game, y: 480, size: 60, color: Skin.ink(1))
            draw(L("Wave %d", info.wave), y: 560, size: 150, color: Skin.accent)
            let line = [L("%d kills", info.kills), info.className].compactMap { $0 }.joined(separator: " · ")
            draw(line, y: 745, size: 52, color: Skin.ink(1))

            // Оружие: картинки в ряд, под ними названия
            let weapons = info.weapons.prefix(4)
            let slot = (size.width - 120) / CGFloat(max(1, weapons.count))
            for (i, weapon) in weapons.enumerated() {
                let x = 60 + slot * (CGFloat(i) + 0.5)
                if let image = AssetStore.image(subdirectory: "weapons", weapon.icon) {
                    image.draw(in: fit(image.size, in: CGRect(x: x - min(slot - 20, 260) / 2, y: 850, width: min(slot - 20, 260), height: 120)))
                }
                draw(weapon.title, y: 985, size: 34, color: Skin.ink(0.8), center: x, width: slot - 20)
            }

            // Усиления: до двух рядов значков
            let perks = Array(info.perks.prefix(maxPerks))
            for (i, perk) in perks.enumerated() {
                let row = i / 7, inRow = min(7, perks.count - row * 7)
                let x = size.width / 2 + (CGFloat(i % 7) - CGFloat(inRow - 1) / 2) * 136
                let y = 1075 + CGFloat(row) * 125
                AssetStore.image(subdirectory: "ui_icons", perk.icon)?.draw(in: CGRect(x: x - 52, y: y, width: 104, height: 104))
                if perk.count > 1 { draw("×\(perk.count)", y: y + 66, size: 38, color: Skin.accent, center: x + 40, width: 90) }
            }
        }
    }

    private static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        let scale = min(rect.width / size.width, rect.height / size.height)
        let s = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height)
    }

    /// Строка по центру; не помещается — уменьшается
    private static func draw(_ text: String, y: CGFloat, size fontSize: CGFloat, color: UIColor, center: CGFloat = size.width / 2,
                             width: CGFloat = size.width - 100) {
        func attributes(_ points: CGFloat) -> [NSAttributedString.Key: Any] {
            let shadow = NSShadow()
            shadow.shadowColor = Skin.ink(0, alpha: 0.9)
            shadow.shadowBlurRadius = 10
            return [.font: UIFont(name: Skin.boldFont, size: points) ?? .boldSystemFont(ofSize: points), .foregroundColor: color, .shadow: shadow]
        }
        var points = fontSize
        var box = (text as NSString).size(withAttributes: attributes(points))
        if box.width > width {
            points = (points * width / box.width).rounded(.down)
            box = (text as NSString).size(withAttributes: attributes(points))
        }
        (text as NSString).draw(at: CGPoint(x: center - box.width / 2, y: y + (fontSize - points) / 2), withAttributes: attributes(points))
    }

    /// Что уходит в системное окно: картинка, текст, ссылка (если игра её задала)
    static func items(_ info: Info, share: PlatformConfig.Share) -> [Any] {
        var items: [Any] = [render(info)]
        let text = [share.title.map { L($0) }, info.game + " — " + L("Wave %d", info.wave)].compactMap { $0 }.joined(separator: "\n")
        items.append(text)
        if let url = share.url { items.append(url) }
        return items
    }

    /// Системное окно; на iPad — всплывающее от кнопки (`anchor` в координатах `view`), без якоря iOS роняет приложение
    static func present(_ info: Info, share: PlatformConfig.Share, from view: UIView, anchor: CGRect) {
        guard let controller = view.window?.rootViewController, controller.presentedViewController == nil else { return }
        let sheet = UIActivityViewController(activityItems: items(info, share: share), applicationActivities: nil)
        // «Сохранить изображение» без пояснения в Info.plist роняет приложение
        if Bundle.main.infoDictionary?["NSPhotoLibraryAddUsageDescription"] == nil { sheet.excludedActivityTypes = [.saveToCameraRoll] }
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = anchor
        sheet.completionWithItemsHandler = { activity, done, _, _ in
            if done { Telemetry.shareDone(wave: info.wave, method: activity?.rawValue ?? "unknown") }
        }
        Telemetry.shareOpened(wave: info.wave)
        controller.present(sheet, animated: true)
    }
}
