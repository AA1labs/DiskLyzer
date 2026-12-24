// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).

/// Folders that a tool can build or download again.
public enum Category: String, CaseIterable, Sendable {
    case node, rust, web, python, go, java, flutter, cpp, terraform, packages, xcode, models, caches, trash

    public var label: String {
        switch self {
        case .node: "node_modules"
        case .rust: "Rust builds"
        case .web: "Web builds"
        case .python: "Python envs"
        case .go: "Go caches"
        case .java: "Java builds"
        case .flutter: "Flutter builds"
        case .cpp: "CMake builds"
        case .terraform: "Terraform"
        case .packages: "Package downloads"
        case .xcode: "Xcode"
        case .models: "AI models"
        case .caches: "App caches"
        case .trash: "Trash"
        }
    }

    public var remedy: String {
        switch self {
        case .node: "Comes back with npm install"
        case .rust: "Comes back with cargo build"
        case .web, .java, .xcode: "Comes back with the next build"
        case .python: "Comes back with a new venv"
        case .go: "Comes back with go build"
        case .flutter: "Comes back with flutter build"
        case .cpp: "Comes back with cmake"
        case .terraform: "Comes back with terraform init"
        case .packages: "Comes back with the next install"
        case .models: "Comes back with a new download"
        case .caches: "The app makes it again"
        case .trash: "Empty the Trash to free the space"
        }
    }

    public var verdict: Verdict {
        switch self {
        case .python, .models, .caches, .trash: .checkFirst
        default: .safe
        }
    }

    public var reason: String {
        switch self {
        case .node: "Installed packages that the project file lists."
        case .rust, .web, .java, .flutter, .cpp: "Build output made from the project's sources."
        case .python: "A Python environment or cache, which may hold packages you added by hand."
        case .go: "Go module or build cache."
        case .terraform: "Providers and modules that Terraform downloads."
        case .packages: "Downloaded packages kept by a package manager."
        case .xcode: "Data that Xcode makes from your projects."
        case .models: "Downloaded AI models, which are large and slow to fetch again."
        case .caches: "An app cache, which may still hold state the app needs."
        case .trash: "Items that are already in the Trash."
        }
    }
}
