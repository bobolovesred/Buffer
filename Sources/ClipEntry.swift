import Foundation

struct ClipImage: Codable, Equatable {
    var fileName: String
    var thumbName: String
    var width: Int
    var height: Int
    var byteSize: Int
    var hash: String
}

enum ClipContent: Codable, Equatable {
    case text(String)
    case image(ClipImage)
    case files([String])
}

struct ClipEntry: Codable, Equatable, Identifiable {
    let id: UUID
    var date: Date
    var content: ClipContent
    var pinned: Bool

    init(id: UUID = UUID(), date: Date = Date(), content: ClipContent, pinned: Bool = false) {
        self.id = id
        self.date = date
        self.content = content
        self.pinned = pinned
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case date
        case content
        case pinned
    }

    /// `pinned` появился позже — старые записи читаем без него.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        content = try container.decode(ClipContent.self, forKey: .content)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    }
}
