import SwiftUI

/// What a screenshot is *of*. Each one has an SF Symbol, a colour and the folder name
/// it gets when sorting by kind.
enum ShotCategory: String, CaseIterable, Identifiable, Codable {
    case code, terminal, error, ticket, chat, email, social, web, receipt, shopping, map,
         design, interface, document, spreadsheet, calendar, meeting, video, settings, photo, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .code: return "Code"
        case .terminal: return "Terminal"
        case .error: return "Errors"
        case .ticket: return "Tickets"
        case .interface: return "App UI"
        case .chat: return "Chats"
        case .email: return "Email"
        case .social: return "Social"
        case .web: return "Web"
        case .receipt: return "Receipts"
        case .shopping: return "Shopping"
        case .map: return "Maps"
        case .design: return "Design"
        case .document: return "Documents"
        case .spreadsheet: return "Spreadsheets"
        case .calendar: return "Calendar"
        case .meeting: return "Meetings"
        case .video: return "Video"
        case .settings: return "Settings"
        case .photo: return "Images"
        case .other: return "Other"
        }
    }

    /// Singular, used in names: "Xcode – Code".
    var singular: String {
        switch self {
        case .error: return "Error"
        case .ticket: return "Ticket"
        case .interface: return "UI"
        case .chat: return "Chat"
        case .receipt: return "Receipt"
        case .map: return "Map"
        case .document: return "Document"
        case .spreadsheet: return "Spreadsheet"
        case .meeting: return "Meeting"
        case .photo: return "Image"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .terminal: return "apple.terminal"
        case .error: return "exclamationmark.triangle.fill"
        case .ticket: return "ticket.fill"
        case .interface: return "macwindow"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .email: return "envelope.fill"
        case .social: return "person.2.wave.2.fill"
        case .web: return "safari.fill"
        case .receipt: return "receipt.fill"
        case .shopping: return "bag.fill"
        case .map: return "map.fill"
        case .design: return "paintpalette.fill"
        case .document: return "doc.text.fill"
        case .spreadsheet: return "tablecells.fill"
        case .calendar: return "calendar"
        case .meeting: return "video.fill"
        case .video: return "play.rectangle.fill"
        case .settings: return "gearshape.fill"
        case .photo: return "photo.fill"
        case .other: return "square.dashed"
        }
    }

    var color: Color {
        switch self {
        case .code: return Color(hex: 0x3D6BFF)
        case .terminal: return Color(hex: 0x2BB673)
        case .error: return Color(hex: 0xFF4D4D)
        case .ticket: return Color(hex: 0x6E5BFF)
        case .interface: return Color(hex: 0x5AA0FF)
        case .chat: return Color(hex: 0x34C3FF)
        case .email: return Color(hex: 0x4C8DFF)
        case .social: return Color(hex: 0xFF2FB9)
        case .web: return Color(hex: 0x12C9B6)
        case .receipt: return Color(hex: 0xFFB627)
        case .shopping: return Color(hex: 0xFF8A3D)
        case .map: return Color(hex: 0x5DD36B)
        case .design: return Color(hex: 0xB45CFF)
        case .document: return Color(hex: 0x8A93A8)
        case .spreadsheet: return Color(hex: 0x1FAF5A)
        case .calendar: return Color(hex: 0xFF5E57)
        case .meeting: return Color(hex: 0x8E6BFF)
        case .video: return Color(hex: 0xFF3B6B)
        case .settings: return Color(hex: 0x9AA0AE)
        case .photo: return Color(hex: 0xF5A623)
        case .other: return Color(hex: 0x8E8E93)
        }
    }
}
