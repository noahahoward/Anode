import CoreGraphics

/// A minimized window's tile on the real Dock: the window's own picture in a rounded rectangle of the window's shape, with the
/// app's icon over its bottom-right corner. Measured 2026-12-26 on a 73 pt tile (slot 77) with a 586 x 488 window: the picture
/// 68.8 x 57.3 pt, centred on the tile; the badge 22 pt, its right edge 1.5 pt inside the picture's and 3.4 pt below the
/// picture's bottom.
public enum DockMinimizedThumbnail {
    /// The longest side of the picture, as a share of the tile.
    public static let boxShare: CGFloat = 0.94
    public static let cornerShare: CGFloat = 0.055
    public static let badgeShare: CGFloat = 0.30
    public static let badgeRightInset: CGFloat = 0.02
    public static let badgeBelow: CGFloat = 0.046

    public struct Layout: Equatable {
        public var picture: CGRect
        public var corner: CGFloat
        public var badge: CGRect
    }

    /// `icon` is the tile's square (AppKit coordinates, origin bottom-left); `pictureSize` is any size of the window's shape.
    public static func layout(in icon: CGRect, pictureSize: CGSize) -> Layout {
        let box = icon.width * boxShare
        let longest = max(pictureSize.width, pictureSize.height)
        let scale = longest > 0 ? box / longest : 0
        let size = CGSize(width: pictureSize.width * scale, height: pictureSize.height * scale)
        let picture = CGRect(x: icon.midX - size.width / 2, y: icon.midY - size.height / 2, width: size.width, height: size.height)
        let side = icon.width * badgeShare
        let badge = CGRect(x: picture.maxX - icon.width * badgeRightInset - side, y: picture.minY - icon.width * badgeBelow,
                           width: side, height: side)
        return Layout(picture: picture, corner: icon.width * cornerShare, badge: badge)
    }
}
