import Foundation
import PSTouchCore

// The picture settings, declared once for PSTouch-iOS's shared settings
// list. The launcher shows them before a game and the game menu during one;
// both change the same saved values (DisplaySettings keys, read by @AppStorage).
// GameScreen applies a change to the running game when the list posts it.
extension DisplaySettings {
    static func registerMenu() {
        let settings = GameSettings.shared
        let scale = GameSetting(key: render, title: "Render", values: [1, 2, 3, 4],
                                 labels: ["1× (original)", "2×", "3×", "4×"], defaultValue: defaultRender)
        scale.icon = "square.resize"
        scale.note = { value, _ in
            let chosen = value as? Int ?? defaultRender
            if chosen != 2, currentMetalFX == "temporal" { return "2× while MetalFX Temporal is on" }
            if chosen > 2, !metalDrawing { return "2× while Drawing is CPU" }
            return nil
        }
        // Temporal needs 2×. Any other choice switches to Spatial.
        scale.didChange = { value, _ in
            if (value as? Int ?? defaultRender) != 2, currentMetalFX == "temporal" {
                settings.setValue(SpatialUpscaler.supported ? "spatial" : "off", forKey: metalFX, title: nil)
            }
        }
        settings.add(scale)

        let modes = ["off"] + (SpatialUpscaler.supported ? ["spatial"] : []) + (TemporalUpscaler.supported ? ["temporal"] : [])
        let names = ["off": "Off", "spatial": "Spatial", "temporal": "Temporal"]
        let upscaler = GameSetting(key: metalFX, title: "MetalFX", values: modes,
                                   labels: modes.map { names[$0] ?? $0 }, defaultValue: "off")
        upscaler.icon = "wand.and.stars"
        upscaler.visible = { _ in modes.count > 1 }
        settings.add(upscaler)

        let size = GameSetting(key: output, title: "Output", values: [0, 2, 3, 4],
                               labels: ["Full screen", "2× (480p)", "3× (720p)", "4× (960p)"], defaultValue: 0)
        size.icon = "display"
        size.visible = { _ in currentMetalFX == "spatial" && SpatialUpscaler.supported }
        settings.add(size)

        // Read when a game starts, so it is a launcher choice only.
        let draw = GameSetting(key: drawing, title: "Drawing", values: ["metal", "software"],
                               labels: ["GPU (Metal)", "CPU (software)"], defaultValue: defaultDrawing)
        draw.icon = "cpu"
        draw.inGame = false
        settings.add(draw)
    }

    private static var currentMetalFX: String { UserDefaults.standard.string(forKey: metalFX) ?? "off" }
}
