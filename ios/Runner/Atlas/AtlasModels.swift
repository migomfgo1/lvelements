import Foundation

enum Kind: String, Codable, CaseIterable {
    case crystal = "Crystals", metal = "Metals", mineral = "Minerals", substance = "Substances"

    // Read pre-English journals without rewriting any user-supplied content.
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let raw = try value.decode(String.self)
        let previous: [String: Kind] = [
            "Кристаллы": .crystal, "Металлы": .metal, "Минералы": .mineral, "Вещества": .substance
        ]
        guard let kind = Kind(rawValue: raw) ?? previous[raw] else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown category")
        }
        self = kind
    }
}

struct Sample: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    var symbol = ""
    var kind = Kind.crystal
    var source = ""
    var origin = ""
    var recipient = ""
    var story = ""
    var strength = 50
    var energy = 50
    var risk = 50
    var artwork = 0
    var photo: String?
    var builtIn = false
}

extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Sample {
    // Artistic scores on a fictional 0...100 scale, not physical measurements.
    private static func sample(_ art: Int, _ name: String, _ symbol: String, _ kind: Kind, _ source: String,
                               _ origin: String, _ recipient: String, _ text: String, _ s: Int, _ e: Int, _ r: Int) -> Sample {
        Sample(id: "sample-\(art)", name: name, symbol: symbol, kind: kind, source: source, origin: origin,
               recipient: recipient, story: text, strength: s, energy: e, risk: r, artwork: art, builtIn: true)
    }

    static let library: [Sample] = [
        sample(1, "Vibranium", "Vb", .metal, "Marvel", "A meteorite in Wakanda", "Wakandan defenders",
               "Vibranium absorbs vibrations and stores the energy of an impact. Some Wakandan suits can release that energy all at once, turning a series of blows into a single shock wave.", 95, 88, 32),
        sample(3, "Mithril", "Mi", .metal, "Middle-earth", "The mines of Khazad-dûm", "Dwarven smiths and warriors",
               "Smiths can draw this light, silvery metal into fine wire. A coat of mithril mail fits under a shirt, weighs almost nothing and can stop a spear.", 91, 24, 5),
        sample(4, "Melange", "Me", .substance, "Dune", "The sands of Arrakis", "Navigators of the Spacing Guild",
               "This cinnamon-scented spice is part of the sandworm life cycle. It gives Navigators the foresight to chart safe paths between stars. Long exposure leads to dependence.", 8, 84, 89),
        sample(5, "Rubedite", "Rb", .crystal, "Crimson Isles", "The crater of Mount Er", "Island glassblowers",
               "Glassblowers hang a shard of rubedite above the furnace. It sings while the glass is hot. When the song fades, the glassblower sets the vessel aside to cool.", 68, 75, 58),
        sample(0, "Kryptonite", "Kt", .crystal, "DC Comics", "The planet Krypton", "Kryptonians, including Superman",
               "Fragments of the shattered planet reached Earth in meteorites. Radiation from green kryptonite weakens Kryptonians. Other colors can have very different effects.", 62, 96, 98),
        sample(2, "Adamantium", "Ad", .metal, "Marvel", "Laboratories on Earth", "Wolverine and armor makers",
               "This synthetic alloy stays workable for only a few minutes. Once it sets, it holds its shape under enormous pressure. A layer of adamantium coats Wolverine’s bones and claws.", 100, 12, 72),
        sample(10, "Kyber", "Ky", .crystal, "Star Wars", "The ice caves of Ilum", "Jedi",
               "A kyber crystal focuses energy inside the hilt of a lightsaber. In the caves of Ilum, young Jedi learn to pick out the call of a single crystal from thousands of others.", 84, 99, 77),
        sample(11, "Beskar", "Bs", .metal, "Star Wars", "Mandalore", "Mandalorian armorers",
               "Fine bands ripple across the metal like waves on water. Mandalorian armorers forge beskar into plates that can withstand blaster fire and blows from a lightsaber.", 98, 18, 12),
        sample(9, "Orichalcum", "Or", .metal, "Atlantis", "The mines of Atlantis", "Temple builders",
               "In Plato’s account of Atlantis, only gold was more precious. The walls of the city gleamed fiery red in the sun where builders had clad them in orichalcum.", 74, 31, 8),
        sample(6, "Ice-nine", "I9", .crystal, "Cat’s Cradle", "Felix Hoenikker’s laboratory", "Water researchers",
               "In Kurt Vonnegut’s novel, a tiny crystal rearranges the water it touches. Each newly frozen patch then seeds the next, spreading the transformation far beyond the first drop.", 59, 41, 100),
        sample(7, "Noctis", "No", .substance, "Night Sea", "Deepwater gardens", "Pilots of underwater cities",
               "A streak of light inside a drop of noctis points toward the nearest shore. Far out at sea, the streak splits into short colored arcs. Pilots then turn to their charts of the currents.", 16, 62, 17),
        sample(8, "Echolite", "Eh", .mineral, "Crimson Isles", "Salt grottoes", "Keepers of oral histories",
               "Sound travels in a slow spiral inside the geode. Crack it open a year later and the last voice to speak at the cave entrance drifts out.", 48, 65, 14),
        sample(12, "Moondew", "Lu", .substance, "Night Sea", "The leaves of night lilies", "Gardeners of floating islands",
               "Pearl-like drops gather on the leaves under a full moon. A single drop on a bud makes the petals unfurl and glow until dawn.", 4, 53, 6),
        sample(13, "Cinderstone", "Pe", .mineral, "Crimson Isles", "Hardened lava flows", "Winter caravans",
               "A black crust traps the heat of an eruption. Caravans carry these stones across cold valleys in trays of sand. When bright veins appear on the surface, it is time to make camp.", 72, 92, 82),
        sample(14, "Aerofluid", "Af", .substance, "Nera Orbit", "The upper atmosphere", "Cloud station pilots",
               "The liquid flows toward pockets of low pressure. In clear tubes on the bridge, the drops show pilots which way a storm is coming long before the first clouds appear.", 7, 45, 28),
        sample(15, "Verdite", "Ve", .mineral, "Nera Orbit", "Fragments of the moon Ai", "Geologists and orbital farmers",
               "Colonies of luminous algae live in the pores of the stone. They flash at the faintest trace of moisture, revealing underground rivers beneath thick layers of basalt.", 54, 59, 35),
        sample(16, "Solarite", "So", .mineral, "Nera Orbit", "The solar reefs", "Lighthouse engineers",
               "Golden needles grow toward the nearest star. In the dark they slowly release the light they stored. A single cluster can keep a beacon lit through a long eclipse.", 41, 95, 49),
        sample(17, "Chronolith", "Ch", .crystal, "Night Sea", "The tidal caves", "Keepers of coastal clocks",
               "A violet spiral turns inside this clear stone. It completes one revolution between tides, even if a traveler carries the crystal far into the mountains.", 82, 87, 67)
    ]
}

