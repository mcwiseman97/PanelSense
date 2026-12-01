import Foundation

struct Choice: Identifiable, Hashable {
    var id: String { value }
    let value: String
    let label: String
    var swatch: String? = nil
}

enum OptionControl {
    case segmented([Choice])
    case numeric([(Double, String)])
    case swatches([Choice])
    case chips([Choice])
    case slider(detents: [Double], left: String, right: String)
}

struct OptionSpec: Identifiable {
    var id: String { key }
    let key: String
    let title: String
    let control: OptionControl
    var defaultString = ""
    var defaultDouble = 0.0
    /// Short controls that can share a row with the next one.
    var half = false
}

enum WorldOptions {
    static func blurb(_ w: WorldID) -> String {
        switch w {
        case .leaves: "A forest floor of individually veined leaves."
        case .water: "A shallow pool over a lit stream bed."
        case .sand: "A garden of raked sand and quiet stones."
        case .tide: "Dark water and plankton that glow where you stir them."
        case .harp: "Strings of light, tuned so any sweep is music."
        case .dots: "A lattice that swells and parts like a lens."
        }
    }

    private static func volume(_ title: String) -> OptionSpec {
        OptionSpec(key: "volume", title: title, control: .slider(detents: [1.0], left: "Quiet", right: "Loud"), defaultDouble: 1.0)
    }

    static func specs(_ w: WorldID) -> [OptionSpec] {
        switch w {
        case .leaves: return [
            OptionSpec(key: "season", title: "Season", control: .swatches([
                Choice(value: "early", label: "Early Autumn", swatch: "leaf.early"), Choice(value: "peak", label: "Peak Autumn", swatch: "leaf.peak"),
                Choice(value: "late", label: "Late Autumn", swatch: "leaf.late"), Choice(value: "spring", label: "Spring Green", swatch: "leaf.spring"),
                Choice(value: "mixed", label: "Mixed", swatch: "leaf.mixed")]), defaultString: "peak"),
            OptionSpec(key: "ground", title: "Ground", control: .swatches([
                Choice(value: "forest", label: "Forest Floor", swatch: "ground.forest"), Choice(value: "stone", label: "Wet Stone", swatch: "ground.stone"),
                Choice(value: "moss", label: "Moss", swatch: "ground.moss")]), defaultString: "forest"),
            OptionSpec(key: "density", title: "Density", control: .segmented([Choice(value: "light", label: "Light"), Choice(value: "full", label: "Full"), Choice(value: "deep", label: "Deep")]), defaultString: "full", half: true),
            OptionSpec(key: "breeze", title: "Breeze", control: .segmented([Choice(value: "off", label: "Off"), Choice(value: "gentle", label: "Gentle")]), defaultString: "gentle", half: true),
            volume("Rustle volume")]
        case .water: return [
            OptionSpec(key: "bed", title: "Bed", control: .swatches([
                Choice(value: "pebbles", label: "River Pebbles", swatch: "bed.pebbles"), Choice(value: "sand", label: "Pale Sand", swatch: "bed.sand"),
                Choice(value: "slate", label: "Dark Slate", swatch: "bed.slate")]), defaultString: "pebbles"),
            OptionSpec(key: "light", title: "Light", control: .swatches([
                Choice(value: "morning", label: "Morning", swatch: "light.morning"), Choice(value: "midday", label: "Midday", swatch: "light.midday"),
                Choice(value: "dusk", label: "Dusk", swatch: "light.dusk")]), defaultString: "morning"),
            OptionSpec(key: "clarity", title: "Clarity", control: .slider(detents: [0.0, 0.45, 1.0], left: "Clear", right: "Deep green"), defaultDouble: 0.45),
            OptionSpec(key: "drops", title: "Ambient drops", control: .segmented([Choice(value: "off", label: "Off"), Choice(value: "rare", label: "Rare"), Choice(value: "often", label: "Often")]), defaultString: "rare", half: true),
            OptionSpec(key: "dropSound", title: "Drop sound", control: .segmented([Choice(value: "glass", label: "Glass"), Choice(value: "soft", label: "Soft"), Choice(value: "off", label: "Off")]), defaultString: "glass", half: true),
            volume("Volume")]
        case .sand: return [
            OptionSpec(key: "sand", title: "Sand", control: .swatches([
                Choice(value: "white", label: "White", swatch: "sandc.white"), Choice(value: "dune", label: "Dune", swatch: "sandc.dune"),
                Choice(value: "grey", label: "Grey", swatch: "sandc.grey")]), defaultString: "dune"),
            OptionSpec(key: "tines", title: "Rake", control: .numeric([(3, "3 tines"), (5, "5 tines"), (7, "7 tines")]), defaultDouble: 5, half: true),
            OptionSpec(key: "stones", title: "Stones", control: .segmented([Choice(value: "three", label: "Three"), Choice(value: "single", label: "One"), Choice(value: "none", label: "None")]), defaultString: "three", half: true),
            OptionSpec(key: "idle", title: "Smooth after idle", control: .segmented([Choice(value: "never", label: "Never"), Choice(value: "1min", label: "1 min"), Choice(value: "5min", label: "5 min")]), defaultString: "never"),
            volume("Volume")]
        case .tide: return [
            OptionSpec(key: "glow", title: "Glow color", control: .swatches([
                Choice(value: "cyan", label: "Sea Cyan", swatch: "glow.cyan"), Choice(value: "violet", label: "Violet", swatch: "glow.violet"),
                Choice(value: "green", label: "Aurora Green", swatch: "glow.green")]), defaultString: "cyan"),
            OptionSpec(key: "afterglow", title: "Afterglow", control: .segmented([Choice(value: "short", label: "Short"), Choice(value: "medium", label: "Medium"), Choice(value: "long", label: "Long")]), defaultString: "medium", half: true),
            OptionSpec(key: "plankton", title: "Plankton", control: .segmented([Choice(value: "sparse", label: "Sparse"), Choice(value: "normal", label: "Normal"), Choice(value: "dense", label: "Dense")]), defaultString: "normal", half: true),
            OptionSpec(key: "chimes", title: "Chimes", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on"),
            volume("Volume")]
        case .harp: return [
            OptionSpec(key: "palette", title: "Palette", control: .swatches([
                Choice(value: "aurora", label: "Aurora", swatch: "pal.aurora"), Choice(value: "ember", label: "Ember", swatch: "pal.ember"),
                Choice(value: "moon", label: "Moonlight", swatch: "pal.moon")]), defaultString: "aurora"),
            OptionSpec(key: "scale", title: "Scale", control: .chips([
                Choice(value: "pentatonic", label: "Major Pentatonic"), Choice(value: "minor", label: "Minor Pentatonic"),
                Choice(value: "lydian", label: "Lydian"), Choice(value: "drone", label: "Drone")]), defaultString: "pentatonic"),
            OptionSpec(key: "strings", title: "Strings", control: .numeric([(5, "5"), (7, "7"), (9, "9")]), defaultDouble: 7, half: true),
            OptionSpec(key: "timbre", title: "Timbre", control: .segmented([Choice(value: "harp", label: "Harp"), Choice(value: "glass", label: "Glass"), Choice(value: "piano", label: "Felt Piano")]), defaultString: "harp", half: true),
            volume("Volume")]
        case .dots: return [
            OptionSpec(key: "color", title: "Color", control: .swatches([
                Choice(value: "accent", label: "System Accent", swatch: "dotc.accent"), Choice(value: "aurora", label: "Aurora", swatch: "dotc.aurora"),
                Choice(value: "mono", label: "Mono", swatch: "dotc.mono")]), defaultString: "accent"),
            OptionSpec(key: "spacing", title: "Spacing", control: .segmented([Choice(value: "fine", label: "Fine"), Choice(value: "regular", label: "Regular"), Choice(value: "wide", label: "Wide")]), defaultString: "regular", half: true),
            OptionSpec(key: "ticks", title: "Ticks", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            OptionSpec(key: "lens", title: "Lens", control: .slider(detents: [0.0, 0.5, 1.0], left: "Soft", right: "Strong"), defaultDouble: 0.5),
            volume("Volume")]
        }
    }
}
