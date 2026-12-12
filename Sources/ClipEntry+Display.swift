import AppKit
import Foundation

/// Как запись выглядит в списке и по чему её искать.
extension ClipEntry {
    var kindSymbolName: String {
        switch content {
        case .text: return "doc.plaintext"
        case .image: return "photo"
        case .files: return "doc.on.doc"
        }
    }

    var imageThumbName: String? {
        if case .image(let image) = content { return image.thumbName }
        return nil
    }

    /// Строка для поиска (уже в нижнем регистре).
    var searchText: String {
        switch content {
        case .text(let text):
            return text.lowercased()
        case .image(let image):
            return "изображение картинка image png \(image.width)x\(image.height)".lowercased()
        case .files(let paths):
            return paths.map { ($0 as NSString).lastPathComponent }.joined(separator: " ").lowercased()
        }
    }

    var title: String {
        switch content {
        case .text(let text):
            return text
                .replacingOccurrences(of: "\n", with: " ⏎ ")
                .replacingOccurrences(of: "\t", with: " ")
        case .image(let image):
            return "Изображение \(image.width)×\(image.height)"
        case .files(let paths):
            let names = paths.map { ($0 as NSString).lastPathComponent }
            if names.count == 1 { return names[0] }
            let head = names.prefix(3).joined(separator: ", ")
            let tail = names.count > 3 ? " и ещё \(names.count - 3)" : ""
            return "\(names.count) \(Self.plural(names.count, "файл", "файла", "файлов")): \(head)\(tail)"
        }
    }

    var subtitle: String {
        let time = Self.dateText(date)
        switch content {
        case .text(let text):
            let count = text.count
            return "\(time) · \(count) \(Self.plural(count, "символ", "символа", "символов"))"
        case .image(let image):
            return "\(time) · \(Self.sizeText(image.byteSize))"
        case .files(let paths):
            return "\(time) · \(paths.count) \(Self.plural(paths.count, "файл", "файла", "файлов"))"
        }
    }

    // MARK: - Форматирование

    /// Заголовок с подсветкой совпадений поиска (для текста).
    func attributedTitle(query: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 12.5)
        let result = NSMutableAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
            ]
        )

        guard !query.isEmpty, case .text = content else { return result }

        let display = title
        let highlightFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        var searchStart = display.startIndex

        while searchStart < display.endIndex,
              let range = display.range(
                  of: query,
                  options: [.caseInsensitive, .diacriticInsensitive],
                  range: searchStart..<display.endIndex,
                  locale: Locale.current
              ) {
            let location = display.distance(from: display.startIndex, to: range.lowerBound)
            let length = display.distance(from: range.lowerBound, to: range.upperBound)
            result.addAttributes(
                [
                    .font: highlightFont,
                    .foregroundColor: NSColor.controlAccentColor,
                ],
                range: NSRange(location: location, length: length)
            )
            searchStart = range.upperBound
        }

        return result
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter
    }()

    private static func dateText(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        return dayFormatter.string(from: date)
    }

    private static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        if mod100 >= 11 && mod100 <= 14 { return many }
        if mod10 == 1 { return one }
        if mod10 >= 2 && mod10 <= 4 { return few }
        return many
    }
}
