import Foundation

struct Aquarium: Identifiable, Hashable {
    let id: String
    let title: String
    let description: String
    let imageName: String

    static let sampleData: [Aquarium] = [
        Aquarium(
            id: "monochrome",
            title: "Monochrome",
            description: "Timeless elegance in\nblack, white, and gray.",
            imageName: "Monochrome"
        ),
        Aquarium(
            id: "planted-shrimp-tank",
            title: "Planted Shrimp Tank",
            description: "A natural paradise\nfor peaceful creatures.",
            imageName: "PlantedShrimpTank"
        ),
        Aquarium(
            id: "betta-pair",
            title: "Betta Pair",
            description: "Harmony in motion.\nTwo bettas, one oasis.",
            imageName: "BettaPair"
        )
    ]
}
