import DiskEngine
import Foundation

/// What the details of a found item say.
struct SweepGuide {
    let what, removal, loses: String

    init(_ item: FoundItem) {
        switch item.kind {
        case .related(let kind): self = Self.leftover(kind)
        case .installer: self = Self.installer((item.path as NSString).pathExtension.lowercased())
        }
    }

    private init(_ what: String, _ removal: String, _ loses: String) {
        (self.what, self.removal, self.loses) = (what, removal, loses)
    }

    private static func leftover(_ kind: RelatedKind) -> SweepGuide {
        switch kind {
        case .caches, .httpStorage, .webKit:
            SweepGuide("Stored copies that an app kept to start or load faster.",
                       "If the app comes back, it makes or downloads them again.",
                       "Offline downloads, or a sign-in to a website inside the app.")
        case .preferences, .savedState:
            SweepGuide("The app's settings, or the windows it had open.",
                       "If the app comes back, it starts as if new.",
                       "Your settings, and possibly a licence key.")
        case .container, .groupContainer, .applicationSupport:
            SweepGuide("The app's own data.", "If the app comes back, this data is not there.",
                       "Documents, projects, saved games or account data kept inside the app.")
        case .logs:
            SweepGuide("Records the app wrote while running.", "Nothing needs them.",
                       "History that could help with an old problem.")
        case .cookies:
            SweepGuide("Website sign-ins the app kept.", "If the app comes back, you sign in again.",
                       "Saved sign-ins.")
        case .launchAgent, .launchDaemon, .privilegedHelper, .applicationScripts:
            SweepGuide("A script or background item the app set up.",
                       "Whatever it started or did no longer happens.",
                       "A background task, if something else still relies on it.")
        }
    }

    private static func installer(_ type: String) -> SweepGuide {
        switch type {
        case "dmg", "iso":
            SweepGuide("A disk image. Often an app download, but it may also hold personal files.",
                       "Installed apps are not affected. To install again, download it again.",
                       "Anything you saved inside it, such as an encrypted image of your own files.")
        case "ipsw":
            SweepGuide("A system image for restoring an iPhone, iPad or Mac.",
                       "It has to be downloaded again for the next restore.",
                       "An older system version that may no longer be offered.")
        default:
            SweepGuide("An installer package.",
                       "What it installed stays. To install again, download it again.",
                       "A version that may no longer be offered.")
        }
    }
}
