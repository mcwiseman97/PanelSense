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
    /// An action button that bumps a token option the world watches.
    case button(label: String, tokenKey: String)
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
        case .sand: "Rake, comb, draw, stamp and set pebbles in a quiet garden of sand."
        case .tide: "Dark water and plankton that glow where you stir them."
        case .harp: "Strings of light, tuned so any sweep is music."
        case .dots: "A lattice that swells and parts like a lens."
        case .candle: "A candle close-up. Wave near the flame; click to snuff or relight."
        case .frost: "Frosted glass over a blurred world. Breathe and wipe to clear it."
        case .snow: "A glass globe of snow. Shake it and watch it settle."
        case .smoke: "Wisps of smoke that curl away from your cursor."
        case .mercury: "Liquid metal beads that merge and split."
        case .pendulum: "A row of pendulums drifting in and out of step."
        case .moss: "A dense, soft surface. Stroke it and the strands comb and spring back."
        case .clay: "A lump of wet clay. Press, smooth and cut it."
        case .origami: "A sheet of paper. Fold it, and unfold it."
        case .rockpool: "A tide pool. Touch the anemones, drag to ripple."
        default: ""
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
            OptionSpec(key: "tool", title: "Tool", control: .swatches([
                Choice(value: "rake", label: "Rake", swatch: "tool.rake"), Choice(value: "comb", label: "Fine comb", swatch: "tool.comb"),
                Choice(value: "finger", label: "Finger", swatch: "tool.finger"), Choice(value: "smoother", label: "Smoother", swatch: "tool.smoother"),
                Choice(value: "stamp", label: "Stamp", swatch: "tool.stamp"), Choice(value: "pebble", label: "Pebble", swatch: "tool.pebble")]), defaultString: "rake"),
            OptionSpec(key: "sand", title: "Sand", control: .swatches([
                Choice(value: "white", label: "White, fine", swatch: "sandc.white"), Choice(value: "dune", label: "Dune, warm", swatch: "sandc.dune"),
                Choice(value: "grey", label: "Volcanic grey", swatch: "sandc.grey"), Choice(value: "black", label: "Obsidian", swatch: "sandc.black")]), defaultString: "dune"),
            OptionSpec(key: "grain", title: "Grain", control: .slider(detents: [0.0, 0.4, 1.0], left: "Fine", right: "Coarse"), defaultDouble: 0.4),
            OptionSpec(key: "tines", title: "Rake tines", control: .numeric([(3, "3"), (5, "5"), (7, "7")]), defaultDouble: 5, half: true),
            OptionSpec(key: "stamp", title: "Stamp", control: .segmented([Choice(value: "shell", label: "Shell"), Choice(value: "leaf", label: "Leaf"), Choice(value: "ring", label: "Ring")]), defaultString: "shell", half: true),
            OptionSpec(key: "stones", title: "Stones", control: .segmented([Choice(value: "three", label: "Classic three"), Choice(value: "single", label: "Single"), Choice(value: "none", label: "None")]), defaultString: "three"),
            OptionSpec(key: "pebblesClear", title: "Placed pebbles", control: .button(label: "Clear all placed pebbles", tokenKey: "clearToken")),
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
        case .candle: return [
            OptionSpec(key: "candle", title: "Candle", control: .swatches([
                Choice(value: "pillar", label: "Pillar", swatch: "grad.efe0bd-b88f55.flame"), Choice(value: "taper", label: "Taper", swatch: "grad.f3e6c8-c9a46a.flame"),
                Choice(value: "votive", label: "Votive", swatch: "grad.e89a45-9a4a14.flame")]), defaultString: "pillar"),
            OptionSpec(key: "flame", title: "Flame", control: .swatches([
                Choice(value: "amber", label: "Amber", swatch: "grad.ffb347-ff7a18"), Choice(value: "gold", label: "Gold", swatch: "grad.ffe08a-ffb300"),
                Choice(value: "rose", label: "Rose", swatch: "grad.ffb0a0-ff6b6b")]), defaultString: "amber"),
            OptionSpec(key: "wax", title: "Wax", control: .swatches([
                Choice(value: "ivory", label: "Ivory", swatch: "grad.fbf1d6-e6d3a8"), Choice(value: "honey", label: "Honey", swatch: "grad.f6b85c-c98a2c"),
                Choice(value: "rose", label: "Rose", swatch: "grad.f6a3a8-c9646c"), Choice(value: "black", label: "Black", swatch: "grad.3a3638-0e0c0d")]), defaultString: "ivory"),
            OptionSpec(key: "room", title: "Room", control: .segmented([Choice(value: "window", label: "Blue-hour window"), Choice(value: "bokeh", label: "Warm lights"), Choice(value: "dark", label: "Dark")]), defaultString: "window"),
            OptionSpec(key: "draft", title: "Draft", control: .segmented([Choice(value: "still", label: "Still"), Choice(value: "gentle", label: "Gentle"), Choice(value: "drafty", label: "Drafty")]), defaultString: "gentle", half: true),
            OptionSpec(key: "drips", title: "Wax drips", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            volume("Volume")]
        case .frost: return [
            OptionSpec(key: "scene", title: "Behind the glass", control: .swatches([
                Choice(value: "city", label: "Night city", swatch: "grad.1b1650-e0457b-ffb347.building.2"), Choice(value: "dawn", label: "Winter dawn", swatch: "grad.f4a58a-9bb4e6-3a4f78.sunrise"),
                Choice(value: "room", label: "Warm room", swatch: "grad.3a1608-b5521e-ffa23e.lightbulb")]), defaultString: "city"),
            OptionSpec(key: "frost", title: "Frost", control: .segmented([Choice(value: "thin", label: "Thin"), Choice(value: "normal", label: "Normal"), Choice(value: "thick", label: "Thick")]), defaultString: "normal", half: true),
            OptionSpec(key: "regrow", title: "Regrows", control: .segmented([Choice(value: "slow", label: "Slowly"), Choice(value: "medium", label: "Steadily"), Choice(value: "fast", label: "Quickly")]), defaultString: "medium", half: true),
            OptionSpec(key: "squeak", title: "Squeak", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on"),
            volume("Volume")]
        case .snow: return [
            OptionSpec(key: "scene", title: "Inside the globe", control: .swatches([
                Choice(value: "village", label: "Village", swatch: "grad.14203c-6a4a8a-f0a05a.house.fill"), Choice(value: "forest", label: "Cabin in the pines", swatch: "grad.0b1a24-1d4a3d-e0b84a.tree.fill")]), defaultString: "village"),
            OptionSpec(key: "time", title: "Time of day", control: .swatches([
                Choice(value: "dusk", label: "Dusk", swatch: "grad.14183a-f0804c.sunset.fill"), Choice(value: "night", label: "Night", swatch: "grad.04061a-1a3070.moon.stars.fill"),
                Choice(value: "dawn", label: "Dawn", swatch: "grad.3a4a8a-ffb07a.sunrise.fill")]), defaultString: "dusk"),
            OptionSpec(key: "glow", title: "Window light", control: .swatches([
                Choice(value: "warm", label: "Amber", swatch: "grad.ffd08a-ff9a3c"), Choice(value: "white", label: "Candle", swatch: "grad.fff3d6-ffd49a"), Choice(value: "cool", label: "Cool", swatch: "grad.bfe6ff-6fb2ff")]), defaultString: "warm"),
            OptionSpec(key: "snow", title: "Snowfall", control: .segmented([Choice(value: "light", label: "Light"), Choice(value: "normal", label: "Normal"), Choice(value: "blizzard", label: "Blizzard")]), defaultString: "normal", half: true),
            OptionSpec(key: "settle", title: "Settles", control: .segmented([Choice(value: "quick", label: "Quickly"), Choice(value: "slow", label: "Slowly")]), defaultString: "slow", half: true),
            OptionSpec(key: "music", title: "Music box", control: .segmented([Choice(value: "off", label: "Off"), Choice(value: "lullaby", label: "Lullaby"), Choice(value: "carol", label: "Carol"), Choice(value: "waltz", label: "Waltz")]), defaultString: "lullaby"),
            volume("Volume")]
        case .smoke: return [
            OptionSpec(key: "source", title: "Source", control: .swatches([
                Choice(value: "incense", label: "Incense", swatch: "grad.3a2418-8a5a34.line.diagonal"), Choice(value: "sage", label: "Sage", swatch: "grad.3b4a36-8fa07c.leaf.fill"),
                Choice(value: "cone", label: "Cone", swatch: "grad.2a1a14-6b3f2a.triangle.fill")]), defaultString: "incense"),
            OptionSpec(key: "tone", title: "Smoke", control: .swatches([
                Choice(value: "silver", label: "Silver", swatch: "grad.f2f4fa-9aa3b8"), Choice(value: "amber", label: "Amber", swatch: "grad.ffd9a8-d98a3a"),
                Choice(value: "violet", label: "Violet", swatch: "grad.d4cbff-7a68e8")]), defaultString: "silver"),
            OptionSpec(key: "style", title: "Style", control: .segmented([Choice(value: "ribbon", label: "Incense ribbon"), Choice(value: "plume", label: "Billowing plume")]), defaultString: "ribbon"),
            OptionSpec(key: "density", title: "Thickness", control: .segmented([Choice(value: "light", label: "Wisp"), Choice(value: "normal", label: "Normal"), Choice(value: "thick", label: "Thick")]), defaultString: "normal", half: true),
            OptionSpec(key: "wind", title: "Air", control: .segmented([Choice(value: "none", label: "Still"), Choice(value: "breeze", label: "Breeze")]), defaultString: "none", half: true),
            volume("Volume")]
        case .mercury: return [
            OptionSpec(key: "metal", title: "Metal", control: .swatches([
                Choice(value: "mercury", label: "Mercury", swatch: "grad.f4f7ff-8d97a8"), Choice(value: "gold", label: "Gold", swatch: "grad.ffe08a-b57a14"),
                Choice(value: "copper", label: "Copper", swatch: "grad.ffb08a-a4482c"), Choice(value: "chrome", label: "Blue chrome", swatch: "grad.b8c8ea-3a4a6a")]), defaultString: "mercury"),
            OptionSpec(key: "count", title: "Beads", control: .segmented([Choice(value: "few", label: "Few large"), Choice(value: "normal", label: "Normal"), Choice(value: "many", label: "Many small")]), defaultString: "normal"),
            OptionSpec(key: "tension", title: "Surface tension", control: .segmented([Choice(value: "loose", label: "Loose"), Choice(value: "normal", label: "Normal"), Choice(value: "sticky", label: "Sticky")]), defaultString: "normal"),
            volume("Volume")]
        case .pendulum: return [
            OptionSpec(key: "palette", title: "Palette", control: .swatches([
                Choice(value: "aurora", label: "Aurora", swatch: "grad.a855f7-3b82f6-22d3a0"), Choice(value: "ember", label: "Ember", swatch: "grad.ff4d3a-ffa23e-ffe08a"),
                Choice(value: "moon", label: "Moonlight", swatch: "grad.f2f4ff-a9b4e8-7a86c8")]), defaultString: "aurora"),
            OptionSpec(key: "count", title: "Pendulums", control: .numeric([(9, "9"), (15, "15"), (21, "21")]), defaultDouble: 15, half: true),
            OptionSpec(key: "period", title: "Realign every", control: .segmented([Choice(value: "fast", label: "30 s"), Choice(value: "classic", label: "60 s"), Choice(value: "slow", label: "2 min")]), defaultString: "classic", half: true),
            OptionSpec(key: "trails", title: "Trails", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            OptionSpec(key: "notes", title: "Notes", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            volume("Volume")]
        case .moss: return [
            OptionSpec(key: "surface", title: "Surface", control: .swatches([
                Choice(value: "moss", label: "Moss", swatch: "grad.3d6a1c-b7d86a.leaf.fill"), Choice(value: "fur", label: "Soft fur", swatch: "grad.9a6a34-f4d89a.pawprint.fill"),
                Choice(value: "velvet", label: "Velvet", swatch: "grad.7a1220-ef5a66.circle.fill")]), defaultString: "moss"),
            OptionSpec(key: "tone", title: "Tone", control: .segmented([Choice(value: "warm", label: "Warm"), Choice(value: "cool", label: "Cool"), Choice(value: "deep", label: "Deep")]), defaultString: "warm"),
            OptionSpec(key: "length", title: "Strand length", control: .segmented([Choice(value: "short", label: "Short"), Choice(value: "medium", label: "Medium"), Choice(value: "long", label: "Long")]), defaultString: "medium", half: true),
            OptionSpec(key: "spring", title: "Combing recovers", control: .segmented([Choice(value: "slow", label: "Slowly"), Choice(value: "medium", label: "Steadily"), Choice(value: "quick", label: "Quickly")]), defaultString: "slow", half: true),
            volume("Volume")]
        case .clay: return [
            OptionSpec(key: "tool", title: "Hands", control: .swatches([
                Choice(value: "auto", label: "Natural", swatch: "grad.b86a44-7a3a22.hand.tap.fill"),
                Choice(value: "thumb", label: "Thumb", swatch: "grad.b86a44-7a3a22.hand.point.up.left.fill"), Choice(value: "palm", label: "Palm", swatch: "grad.b86a44-7a3a22.hand.raised.fill"),
                Choice(value: "wire", label: "Wire", swatch: "grad.b86a44-7a3a22.scissors")]), defaultString: "auto"),
            OptionSpec(key: "wheel", title: "Potter's wheel", control: .segmented([Choice(value: "off", label: "Off"), Choice(value: "on", label: "On")]), defaultString: "off"),
            OptionSpec(key: "clay", title: "Clay", control: .swatches([
                Choice(value: "terracotta", label: "Terracotta", swatch: "grad.d98a62-9e4a2c"), Choice(value: "stoneware", label: "Stoneware", swatch: "grad.b4b4b8-6e6e74"),
                Choice(value: "porcelain", label: "Porcelain", swatch: "grad.f6f0e6-cfc6b6"), Choice(value: "dark", label: "Dark clay", swatch: "grad.5a382c-2a1a14")]), defaultString: "terracotta"),
            OptionSpec(key: "wetness", title: "Wetness", control: .segmented([Choice(value: "matte", label: "Matte"), Choice(value: "damp", label: "Damp"), Choice(value: "glossy", label: "Wet")]), defaultString: "glossy", half: true),
            OptionSpec(key: "prints", title: "Fingerprints", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            volume("Volume")]
        case .origami: return [
            OptionSpec(key: "paper", title: "Paper", control: .swatches([
                Choice(value: "coral", label: "Coral", swatch: "grad.f0624f-d4433a"), Choice(value: "indigo", label: "Indigo", swatch: "grad.3d57a8-23366f"),
                Choice(value: "sage", label: "Sage", swatch: "grad.9fbf9f-6f8f6f"), Choice(value: "washi", label: "Washi", swatch: "grad.f4ebd8-d8c9a8")]), defaultString: "coral"),
            OptionSpec(key: "reverse", title: "Reverse side", control: .segmented([Choice(value: "white", label: "White"), Choice(value: "contrast", label: "Contrast"), Choice(value: "gold", label: "Gold foil")]), defaultString: "white"),
            OptionSpec(key: "texture", title: "Paper texture", control: .segmented([Choice(value: "smooth", label: "Smooth"), Choice(value: "washi", label: "Washi"), Choice(value: "handmade", label: "Handmade")]), defaultString: "washi"),
            volume("Volume")]
        case .rockpool: return [
            OptionSpec(key: "tint", title: "Anemones", control: .swatches([
                Choice(value: "pink", label: "Rose", swatch: "grad.f5a3c0-c93a6c"), Choice(value: "green", label: "Green", swatch: "grad.bff2a0-1f8a4a"),
                Choice(value: "orange", label: "Orange", swatch: "grad.ffe08a-e5601a"), Choice(value: "violet", label: "Violet", swatch: "grad.e0c8ff-7240c0")]), defaultString: "pink"),
            OptionSpec(key: "anemones", title: "How many", control: .segmented([Choice(value: "few", label: "Few"), Choice(value: "some", label: "Some"), Choice(value: "many", label: "Many")]), defaultString: "some", half: true),
            OptionSpec(key: "fish", title: "Fish", control: .segmented([Choice(value: "none", label: "None"), Choice(value: "few", label: "A few"), Choice(value: "shoal", label: "Shoal")]), defaultString: "few", half: true),
            OptionSpec(key: "kelp", title: "Seaweed", control: .segmented([Choice(value: "none", label: "None"), Choice(value: "some", label: "Some"), Choice(value: "lots", label: "Lots")]), defaultString: "some", half: true),
            OptionSpec(key: "crab", title: "Hermit crab", control: .segmented([Choice(value: "on", label: "On"), Choice(value: "off", label: "Off")]), defaultString: "on", half: true),
            OptionSpec(key: "light", title: "Light", control: .segmented([Choice(value: "morning", label: "Morning"), Choice(value: "midday", label: "Midday"), Choice(value: "dusk", label: "Dusk")]), defaultString: "midday", half: true),
            OptionSpec(key: "clarity", title: "Clarity", control: .slider(detents: [0.0, 0.2, 1.0], left: "Clear", right: "Deep green"), defaultDouble: 0.04),
            OptionSpec(key: "dropSound", title: "Drop sound", control: .segmented([Choice(value: "glass", label: "Glass"), Choice(value: "soft", label: "Soft"), Choice(value: "off", label: "Off")]), defaultString: "glass"),
            volume("Volume")]
        default: return [volume("Volume")]
        }
    }
}
