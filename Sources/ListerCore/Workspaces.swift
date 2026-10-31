import Foundation

/// A workspace stores navigation, not transient selection or folder formats.
public struct WorkspaceTab: Codable, Equatable {
    public var url: URL
    public var lock: Int
    public var home: URL?

    public init(url: URL, lock: Int, home: URL?) {
        self.url = url
        self.lock = lock
        self.home = home
    }
}

public struct Workspace: Codable, Equatable {
    public var name: String
    public var left: [WorkspaceTab]
    public var right: [WorkspaceTab]
    public var leftIndex: Int
    public var rightIndex: Int
    public var dualPane: Bool
    public var sourceRight: Bool

    public init(name: String, left: [WorkspaceTab], right: [WorkspaceTab], leftIndex: Int,
                rightIndex: Int, dualPane: Bool, sourceRight: Bool) {
        self.name = name
        self.left = left
        self.right = right
        self.leftIndex = leftIndex
        self.rightIndex = rightIndex
        self.dualPane = dualPane
        self.sourceRight = sourceRight
    }
}
