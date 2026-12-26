import SwiftUI

/// Something that plugs into the island: it posts flashes, a staying sign or a
/// row on the model's board, and may offer a tool view.
protocol IslandFeature: AnyObject {
    /// Also the name of its switch in Settings.
    var id: String { get }
    func start(_ model: IslandModel)
    /// Stops watching. The frame clears what it posted.
    func stop()
    /// The user has just switched it on: the moment to ask for a permission. Never
    /// called at launch.
    func ask()
    /// Its row's button.
    func act()
    var tool: IslandTool? { get }
}

extension IslandFeature {
    func act() {}
    func ask() {}
    var tool: IslandTool? { nil }
}

/// A view behind an icon. Tools get their own icon in order while the strip has
/// room; the rest are listed under "more".
struct IslandTool: Identifiable {
    let id, title, symbol: String
    /// Needs the wide island.
    var wide = false
    let view: () -> AnyView
    /// A live picture in place of the symbol, at the given height.
    var icon: ((CGFloat) -> AnyView)?
}
