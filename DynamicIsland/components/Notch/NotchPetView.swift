/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import AppKit
import Combine
import Defaults
import SwiftUI

// MARK: - Species

/// The mascots the user can pick. All are original pixel art drawn for Atoll.
enum NotchPetSpecies: String, CaseIterable, Identifiable, Defaults.Serializable {
    case monkey
    case cat
    case panda
    case girl

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monkey: return "Monkey"
        case .cat: return "Cat"
        case .panda: return "Panda"
        case .girl: return "Girl"
        }
    }

    fileprivate var art: PetArt {
        switch self {
        case .monkey: return .monkey
        case .cat: return .cat
        case .panda: return .panda
        case .girl: return .girl
        }
    }
}

// MARK: - Sprite

/// One mascot's pixel art: a front view with the arms raised to grip an
/// edge, drawn as the left half of a character grid and mirrored.
fileprivate struct PetArt {
    /// Left half of the body; the right half mirrors it.
    let leftHalf: [String]
    let palette: [Character: Color]
    /// Pixels of each tail swish frame (row, column), filled with `tailFill`.
    let tails: [[(Int, Int)]]
    let tailFill: Character
    /// Left-half eye pixels to repaint when the eyes close.
    let blink: [(row: Int, column: Int, to: Character)]
    /// Rows holding the feet, which swing while climbing.
    let feetRows: ClosedRange<Int>
    /// What the free hand carries while climbing a side wall, as rows of the
    /// climbing canvas's leftmost nine columns starting at `heldItemTopRow`
    /// (arm included; '.' keeps what is underneath).
    let heldItem: [String]
    let heldItemTopRow: Int
    /// The item after the first bite, and the bare hand once it's eaten,
    /// laid out like `heldItem`.
    let halfItem: [String]
    let emptyItem: [String]
    /// Cells of the item grid that are the upper arm, left out when the
    /// item is raised to the mouth, and pixels that close the paw there.
    let liftDrop: [(row: Int, column: Int)]
    let liftClose: [(row: Int, column: Int, to: Character)]
    /// Canvas row the food's top is raised to: just under the open mouth.
    let mouthRow: Int
    /// The item colour the crumbs take.
    let crumb: Character
    /// Rows of the raised left arm, cleared when it's lowered to carry.
    var raisedArmRows: Range<Int> = 0..<5
    let mouthOpen: [(row: Int, column: Int, to: Character)]
    /// For a rider rather than a climber: the whole side-wall drawing (a
    /// seat bolted to the wall on its right), in place of the climbing
    /// pose, and the column where it meets the wall.
    var seatBody: [String]? = nil
    var seatEdge: Int = 0

    /// Rides a seat round the notch instead of climbing hand over hand.
    var rides: Bool { seatBody != nil }
    // Left-half pixels to repaint with the mouth open mid-bite: see
    // `mouthOpen` below.

    static let width = 22
    static let height = 24
    /// The climbing canvas runs taller, for an item held below the feet.
    static let climbHeight = 30
    /// The body's centre line, in pixels from the left edge.
    static let centerX: CGFloat = 9
    /// The climbing pose is drawn on a wider canvas, shifted right to make
    /// room for the held item on the left.
    static let climbPad = 7
    static let climbWidth = 29

    /// First column of the left arm (its outline), in the left half.
    var armColumn: Int {
        Array(leftHalf[1]).firstIndex { $0 != "." } ?? 2
    }

    /// Right edge of the raised hand in the climbing canvas, in pixels.
    var climbHandEdge: CGFloat {
        if rides { return CGFloat(seatEdge) }
        return CGFloat(Self.climbPad + leftHalf[0].count * 2 - armColumn)
    }

    static let monkey = PetArt(
        leftHalf: [
            "..kkk....",
            "..kfk....",
            "..kbk....",
            "..kbk....",
            "..kbk.kkk",
            "..kbkkbbb",
            ".kkbbbbbb",
            "kfkbbffbb",
            "kffbfefbb",
            ".kkbfwfff",
            "..kbfffff",
            "..kbffkff",
            "..kbfffkk",
            "...kbffff",
            "...kkbbbb",
            "....kbbff",
            "....kbbff",
            "....kbbbb",
            ".....kbk.",
            ".....kfk.",
            ".....kkk.",
        ],
        palette: [
            "k": Color(red: 0.11, green: 0.07, blue: 0.05),
            "b": Color(red: 0.47, green: 0.29, blue: 0.16),
            "f": Color(red: 0.93, green: 0.78, blue: 0.59),
            "e": Color(red: 0.08, green: 0.06, blue: 0.05),
            "w": .white,
            "y": Color(red: 0.99, green: 0.86, blue: 0.31),
            "Y": Color(red: 0.86, green: 0.67, blue: 0.16),
            "N": Color(red: 0.43, green: 0.31, blue: 0.16),
        ],
        tails: [
            [(16, 12), (17, 13), (18, 14), (19, 15), (20, 16), (21, 17), (21, 18), (20, 19), (19, 19), (19, 18)],
            [(16, 12), (17, 13), (18, 13), (19, 14), (20, 15), (21, 16), (22, 17), (22, 18), (21, 19), (20, 19)],
        ],
        tailFill: "b",
        blink: [(8, 5, "k"), (9, 5, "f")],
        feetRows: 18...20,
        // A banana.
        heldItem: [
            "....kk....",
            "....kNk...",
            "...kyyk.kk",
            "..kyyYkkbk",
            ".kyyYkkbk.",
            ".kyyYkfk..",
            "kyyYkfk...",
            "kyyYk.....",
            "kyyYk.....",
            ".kyyYk....",
            "..kyyk....",
            "...kk.....",
        ],
        heldItemTopRow: 9,
        halfItem: [
            "..........",
            "..........",
            "........kk",
            "......kkbk",
            "..k.kkkbk.",
            ".kyyYkfk..",
            "kyyYkfk...",
            "kyyYk.....",
            "kyyYk.....",
            ".kyyYk....",
            "..kyyk....",
            "...kk.....",
        ],
        emptyItem: [
            "..........",
            "..........",
            "........kk",
            "......kkbk",
            ".....kkbk.",
            ".....kfk..",
            "....kfk...",
            "....kk....",
        ],
        liftDrop: [(2, 8), (2, 9), (3, 7), (3, 8), (3, 9), (4, 7), (4, 8)],
        liftClose: [(4, 6, "k"), (4, 7, "k"), (6, 7, "k")],
        mouthRow: 13,
        crumb: "y",
        mouthOpen: [(12, 7, "k"), (12, 8, "k"), (13, 7, "k"), (13, 8, "k")]
    )

    static let cat = PetArt(
        leftHalf: [
            "..kkk....",
            "..kwk....",
            "..kok....",
            "..kok.k..",
            "..kokkok.",
            "..kooookk",
            "..koooooo",
            "..kooodoo",
            "..koooooo",
            "..kooweoo",
            "..kooeeoo",
            "..kooooop",
            "..koooowk",
            "...kooooo",
            "....kkooo",
            "....koodo",
            "....koooo",
            ".....kwk.",
            ".....kkk.",
        ],
        palette: [
            "k": Color(red: 0.12, green: 0.09, blue: 0.07),
            "o": Color(red: 0.94, green: 0.59, blue: 0.24),
            "d": Color(red: 0.78, green: 0.41, blue: 0.14),
            "w": Color(red: 0.98, green: 0.94, blue: 0.88),
            "e": Color(red: 0.10, green: 0.10, blue: 0.12),
            "p": Color(red: 0.94, green: 0.47, blue: 0.55),
            "s": Color(red: 0.59, green: 0.75, blue: 0.86),
            "S": Color(red: 0.31, green: 0.47, blue: 0.65),
        ],
        tails: [
            [(16, 12), (17, 13), (18, 13), (19, 13), (20, 14)],
            [(16, 12), (17, 12), (18, 13), (19, 14), (20, 14)],
        ],
        tailFill: "o",
        blink: [(9, 5, "o"), (9, 6, "o")],
        feetRows: 17...18,
        // A fish, held by the tail.
        heldItem: [
            "kk..kk....",
            "kSk.kSk...",
            ".kSkSk..kk",
            "..kSk.kkok",
            "..kwkkok..",
            "..kwkk....",
            ".kssk.....",
            "kSsssk....",
            "kSsswk....",
            "kSsswk....",
            "kSeswk....",
            "kSsswk....",
            ".kssk.....",
            "..kk......",
        ],
        heldItemTopRow: 10,
        halfItem: [
            "..........",
            "..........",
            "........kk",
            "......kkok",
            ".....kok..",
            "..k.kok...",
            ".kssk.....",
            "kSsssk....",
            "kSsswk....",
            "kSsswk....",
            "kSeswk....",
            "kSsswk....",
            ".kssk.....",
            "..kk......",
        ],
        emptyItem: [
            "..........",
            "..........",
            "........kk",
            "......kkok",
            ".....kok..",
            ".....kk...",
        ],
        liftDrop: [(2, 8), (2, 9), (3, 8), (3, 9)],
        liftClose: [(3, 8, "k")],
        mouthRow: 13,
        crumb: "s",
        mouthOpen: [(12, 7, "k"), (13, 7, "k"), (13, 8, "p")]
    )

    static let panda = PetArt(
        leftHalf: [
            "kkk......",
            "knk......",
            "knk......",
            "knk.kkk..",
            "knkknnnk.",
            "knkknnnkk",
            "knk.kkwww",
            "knk.kwwww",
            "knkkwwnnw",
            "knkkwnenw",
            "knkkwnnww",
            "knkkwwwwk",
            "knkkwwwkw",
            ".kk.kwwwk",
            "...kkwwww",
            "...knnnnn",
            "...knwwww",
            "...knwwww",
            "...knnnnn",
            "....knnk.",
            "....knnk.",
            "....kkkk.",
        ],
        palette: [
            "k": Color(red: 0.10, green: 0.10, blue: 0.11),
            "n": Color(red: 0.22, green: 0.22, blue: 0.24),
            "w": Color(red: 0.96, green: 0.96, blue: 0.94),
            "e": .white,
            "g": Color(red: 0.47, green: 0.78, blue: 0.35),
            "G": Color(red: 0.27, green: 0.55, blue: 0.22),
            "L": Color(red: 0.73, green: 0.92, blue: 0.59),
        ],
        // A panda's tail is tucked away out of sight.
        tails: [[], []],
        tailFill: "w",
        blink: [(9, 6, "n")],
        feetRows: 19...21,
        // A stalk of bamboo.
        heldItem: [
            "kk...kk...",
            "kgk.kgk...",
            ".kgkgk....",
            "..kGGk....",
            "..kgLk....",
            "..kgLk....",
            "..kGGk....",
            "..kgLk....",
            "..kgLk....",
            "..kgLk....",
            "..kgLkkk..",
            "..kgnnnk..",
            "..kgLkk...",
            "..kGGk....",
            "..kgLk....",
            "..kgLk....",
            "..kgLk....",
            "..kkkk....",
        ],
        heldItemTopRow: 3,
        halfItem: [
            "..........",
            "..........",
            "..........",
            "..........",
            "..........",
            "..........",
            "..kk.k....",
            "..kgLk....",
            "..kgLk....",
            "..kgLk....",
            "..kgLkkk..",
            "..kgnnnk..",
            "..kgLkk...",
            "..kGGk....",
            "..kgLk....",
            "..kgLk....",
            "..kgLk....",
            "..kkkk....",
        ],
        emptyItem: [],
        liftDrop: [(10, 7), (11, 7)],
        liftClose: [(11, 7, "k")],
        mouthRow: 12,
        crumb: "g",
        mouthOpen: [(12, 7, "k"), (12, 8, "k")]
    )

    /// Long black hair and square black glasses. She doesn't climb: she
    /// rides a swing under the notch and a seat bolted to its side walls.
    static let girl = PetArt(
        leftHalf: [
            "r........",
            "r..kkkkkk",
            "r.khhhhhh",
            "rkhhhhhhh",
            "rkhhhhhhh",
            "rkhhhhhhf",
            "rkhhhhhff",
            "rkhhhhfff",
            "rkhhfffff",
            "rkhGGGGGG",
            "rkhGfefGf",
            "rkhGfefGf",
            "rkhGGGGGf",
            "rkhfFffff",
            "rkhfffffm",
            "rkhhhhkff",
            "kffhhppww",
            "kffppppPp",
            "rkkkpppPp",
            "r..kjjjjj",
            "kdddddddd",
            "kDDDDDDDD",
            "....kfk..",
            "....kkk..",
        ],
        palette: [
            "k": Color(red: 0.10, green: 0.08, blue: 0.09),
            "h": Color(red: 0.16, green: 0.13, blue: 0.15),
            "f": Color(red: 0.98, green: 0.85, blue: 0.75),
            "F": Color(red: 0.96, green: 0.65, blue: 0.63),
            "G": Color(red: 0.05, green: 0.04, blue: 0.05),
            "e": Color(red: 0.12, green: 0.09, blue: 0.11),
            "w": Color(red: 0.98, green: 0.98, blue: 0.96),
            "p": Color(red: 0.77, green: 0.66, blue: 0.89),
            "P": Color(red: 0.61, green: 0.49, blue: 0.76),
            "j": Color(red: 0.38, green: 0.50, blue: 0.71),
            "m": Color(red: 0.80, green: 0.35, blue: 0.39),
            "r": Color(red: 0.84, green: 0.70, blue: 0.50),
            "d": Color(red: 0.66, green: 0.42, blue: 0.24),
            "D": Color(red: 0.44, green: 0.27, blue: 0.15),
            "c": Color(red: 0.77, green: 0.43, blue: 0.16),
            "C": Color(red: 0.59, green: 0.28, blue: 0.09),
            "o": Color(red: 0.93, green: 0.67, blue: 0.31),
            "b": Color(red: 0.96, green: 0.93, blue: 0.84),
        ],
        tails: [[], []],
        tailFill: "w",
        blink: [(10, 5, "f")],
        feetRows: 22...23,
        // A chicken drumstick, held by the bone.
        heldItem: [
            ".kkkk.....",
            "koocck....",
            "koccck....",
            "kccccck...",
            "kCcccCk...",
            ".kCCCk....",
            "..kbkkkkkk",
            "..kbffpppp",
            ".kbkkfkkkk",
            ".kbbk.....",
            "..kk......",
        ],
        heldItemTopRow: 10,
        halfItem: [
            "..........",
            "..........",
            "..........",
            "kk.kcck...",
            "kCcccCk...",
            ".kCCCk....",
            "..kbkkkkkk",
            "..kbffpppp",
            ".kbkkfkkkk",
            ".kbbk.....",
            "..kk......",
        ],
        emptyItem: [
            "..........",
            "..........",
            "..........",
            "..........",
            "..........",
            "..........",
            "....kkkkkk",
            "...kffpppp",
            "....kfkkkk",
            "....kk....",
        ],
        liftDrop: [(6, 7), (6, 8), (6, 9), (7, 7), (7, 8), (7, 9), (8, 7), (8, 8), (8, 9)],
        liftClose: [(7, 6, "k")],
        mouthRow: 15,
        crumb: "c",
        mouthOpen: [(14, 7, "k"), (14, 8, "k")],
        seatBody: [
            ".............................",
            "..........kkkkkkkkkkkk.......",
            ".........khhhhhhhhhhhhk......",
            "........khhhhhhhhhhhhhhk.....",
            "........khhhhhhhhhhhhhhk.....",
            "........khhhhhhffhhhhhhk.....",
            "........khhhhhffffhhhhhk.....",
            "........khhhhffffffhhhhk.....",
            "........khhffffffffffhhk.....",
            "........khGGGGGGGGGGGGhk.....",
            "........khGfefGffGfefGhk.....",
            "........khGfefGffGfefGhk.....",
            "........khGGGGGffGGGGGhk.....",
            "........khfFffffffffFfhk...k.",
            "........khfffffmmfffffhk...Dk",
            "..........hhhkffffkhhhhk...Dk",
            "..........khppwwwwpphhffk..Dk",
            "..........ppppPppPppppffk..Dk",
            "..........kpppPppPpppkkk...Dk",
            "..........kjjjjjjjjjjk.....Dk",
            "........kddddddddddddddddddDk",
            "........kDDDDDDDDDDDDDDDDDDDk",
            "...........kfk....kfk.kD...Dk",
            "...........kkk....kkk..kD..Dk",
            "........................kD.Dk",
            ".........................kDDk",
            "...........................k.",
        ],
        seatEdge: 30
    )
}

/// How much of the snack is left.
private enum HeldFood: Hashable {
    case full
    case half
    case none
}

/// What the free hand is doing while clinging to a wall.
private enum HeldItemState: Hashable {
    /// Down at the side.
    case held(HeldFood)
    /// Raised toward the mouth: 0 at the side, 1 at the mouth.
    case lifted(HeldFood, Double)
    /// The empty hand reaching behind the back: 1 out of sight.
    case reaching(Double)
    /// A fresh snack coming out from behind the back: 1 still hidden.
    case pulling(Double)

    static let full = HeldItemState.held(.full)
}

private enum PetPose: Equatable {
    case hang
    case blink
    /// Hand over hand: one paw has let go of the edge.
    case reach(leftPawUp: Bool)
    case sleep
}

private enum PetSprite {
    private struct CacheKey: Hashable {
        let species: NotchPetSpecies
        let climbing: Bool
    }

    private static var cache: [CacheKey: [[Character]]] = [:]

    /// The bare body: hanging with both arms up, or climbing a wall with the
    /// left arm lowered (the item is drawn on top per frame).
    private static func body(for species: NotchPetSpecies, climbing: Bool) -> [[Character]] {
        let key = CacheKey(species: species, climbing: climbing)
        if let cached = cache[key] { return cached }
        let art = species.art
        let pad = climbing ? PetArt.climbPad : 0
        let width = climbing ? PetArt.climbWidth : PetArt.width
        if climbing, let seat = art.seatBody {
            var rows = seat.map { line -> [Character] in
                let row = Array(line.prefix(width))
                return row + Array(repeating: ".", count: width - row.count)
            }
            while rows.count < PetArt.climbHeight { rows.append(Array(repeating: ".", count: width)) }
            cache[key] = rows
            return rows
        }
        var rows = art.leftHalf.map { row -> [Character] in
            let left = Array(row)
            let body = Array(repeating: Character("."), count: pad) + left + left.reversed()
            return body + Array(repeating: ".", count: width - body.count)
        }
        let height = climbing ? PetArt.climbHeight : PetArt.height
        while rows.count < height { rows.append(Array(repeating: ".", count: width)) }
        if climbing {
            // Lower the left arm: drop the part raised above the head...
            for row in art.raisedArmRows {
                for column in (pad + art.armColumn)..<(pad + art.armColumn + 3) { rows[row][column] = "." }
            }
        }
        cache[key] = rows
        return rows
    }

    /// Draws the lowered arm and what it holds, as rows of the item grid,
    /// moved by (dx, dy). Behind the body it only shows where the body
    /// isn't.
    private static func overlay(
        _ lines: [[Character]],
        on rows: inout [[Character]],
        art: PetArt,
        dx: Int = 0,
        dy: Int = 0,
        behind bare: [[Character]]? = nil
    ) {
        for (offset, line) in lines.enumerated() {
            let row = art.heldItemTopRow + offset + dy
            guard rows.indices.contains(row) else { continue }
            for (index, code) in line.enumerated() where code != "." {
                let column = index + dx
                guard rows[row].indices.contains(column) else { continue }
                if let bare, bare[row][column] != "." { continue }
                rows[row][column] = code
            }
        }
    }

    private static func grid(_ art: PetArt, _ food: HeldFood) -> [[Character]] {
        switch food {
        case .full: return art.heldItem.map(Array.init)
        case .half: return art.halfItem.map(Array.init)
        case .none: return art.emptyItem.map(Array.init)
        }
    }

    private struct LiftKey: Hashable {
        let species: NotchPetSpecies
        let food: HeldFood
    }

    private static var liftCache: [LiftKey: (grid: [[Character]], dx: Int, dy: Int)] = [:]

    /// The item as held up to the mouth (paw and food, no upper arm), and
    /// how far it moves to get there: the food's top to the mouth, centred
    /// on the face.
    static func lifted(_ species: NotchPetSpecies, _ food: HeldFood) -> (grid: [[Character]], dx: Int, dy: Int) {
        let key = LiftKey(species: species, food: food)
        if let cached = liftCache[key] { return cached }
        let art = species.art
        // The bare paw rises as far as the last bite did.
        let aim = food == .none ? HeldFood.half : food
        var lines = grid(art, food)
        for cell in art.liftDrop where lines.indices.contains(cell.row) && lines[cell.row].indices.contains(cell.column) {
            lines[cell.row][cell.column] = "."
        }
        for cell in art.liftClose where lines.indices.contains(cell.row) && lines[cell.row].indices.contains(cell.column) {
            lines[cell.row][cell.column] = cell.to
        }
        var aimLines = grid(art, aim)
        for cell in art.liftDrop where aimLines.indices.contains(cell.row) && aimLines[cell.row].indices.contains(cell.column) {
            aimLines[cell.row][cell.column] = "."
        }
        var dx = 0, dy = 0
        let faceCenter = PetArt.climbPad + art.leftHalf[0].count
        if let top = aimLines.firstIndex(where: { $0.contains { $0 != "." } }) {
            let columns = aimLines[top].indices.filter { aimLines[top][$0] != "." }
            dx = faceCenter - (columns.min()! + columns.max()! + 1) / 2
            dy = art.mouthRow - (art.heldItemTopRow + top)
        }
        let result = (lines, dx, dy)
        liftCache[key] = result
        return result
    }

    static func pixels(
        species: NotchPetSpecies,
        pose: PetPose,
        climbing: Bool = false,
        item: HeldItemState = .full,
        mouthOpen: Bool = false,
        tailPhase: Int,
        feetShift: Int
    ) -> [[Character]] {
        let art = species.art
        let pad = climbing ? PetArt.climbPad : 0
        let width = climbing ? PetArt.climbWidth : PetArt.width
        let height = climbing ? PetArt.climbHeight : PetArt.height
        var rows = body(for: species, climbing: climbing)
        let mirror = art.leftHalf[0].count * 2 - 1

        switch pose {
        case .hang:
            break
        case .blink, .sleep:
            for pixel in art.blink {
                rows[pixel.row][pad + pixel.column] = pixel.to
                rows[pixel.row][pad + mirror - pixel.column] = pixel.to
            }
        case .reach where climbing:
            break
        case .reach(let leftPawUp):
            // The released arm drops two pixels below the edge.
            let arm = art.armColumn
            let columns = leftPawUp ? (mirror - arm - 2)...(mirror - arm) : arm...(arm + 2)
            for _ in 0..<2 {
                for row in stride(from: 4, through: 1, by: -1) {
                    for column in columns { rows[row][column] = rows[row - 1][column] }
                }
                for column in columns { rows[0][column] = "." }
            }
        }

        if feetShift != 0 {
            // Only the body's columns: a seat's bracket stays put.
            let span = pad..<min(width, pad + art.leftHalf[0].count * 2 + 4)
            for row in art.feetRows {
                let original = rows[row]
                for column in span {
                    let source = column - feetShift
                    rows[row][column] = span.contains(source) ? original[source] : "."
                }
            }
        }

        let tail = art.tails[tailPhase % art.tails.count].map { ($0.0, $0.1 + pad) }
        for (row, column) in tail where rows[row][column] == "." { rows[row][column] = art.tailFill }
        for (row, column) in tail {
            for (dr, dc) in [(0, -1), (0, 1), (1, 0), (-1, 0)] {
                let r = row + dr, c = column + dc
                if (0..<height).contains(r), (0..<width).contains(c), rows[r][c] == "." { rows[r][c] = "k" }
            }
        }

        // The snack goes on last, so the swinging feet never drag it along.
        if climbing {
            let bare = rows
            // How far behind the back the hand goes to fetch a new snack.
            let behindShift = 9.0
            switch item {
            case .held(let food):
                overlay(grid(art, food), on: &rows, art: art)
            case .lifted(let food, let progress):
                let lift = lifted(species, food)
                let p = min(max(progress, 0), 1)
                overlay(
                    lift.grid,
                    on: &rows,
                    art: art,
                    dx: Int((Double(lift.dx) * p).rounded()),
                    dy: Int((Double(lift.dy) * p).rounded())
                )
            case .reaching(let progress):
                overlay(grid(art, .none), on: &rows, art: art, dx: Int((behindShift * progress).rounded()), behind: bare)
            case .pulling(let progress):
                overlay(grid(art, .full), on: &rows, art: art, dx: Int((behindShift * progress).rounded()), behind: bare)
            }
            if mouthOpen {
                for pixel in art.mouthOpen {
                    rows[pixel.row][pad + pixel.column] = pixel.to
                    rows[pixel.row][pad + mirror - pixel.column] = pixel.to
                }
            }
        }
        return rows
    }
}

private struct PetSpriteView: View {
    let species: NotchPetSpecies
    let pose: PetPose
    var climbing = false
    var item: HeldItemState = .full
    var mouthOpen = false
    let tailPhase: Int
    let feetShift: Int
    let pixelSize: CGFloat

    var body: some View {
        let pixels = PetSprite.pixels(
            species: species,
            pose: pose,
            climbing: climbing,
            item: item,
            mouthOpen: mouthOpen,
            tailPhase: tailPhase,
            feetShift: feetShift
        )
        let palette = species.art.palette
        Canvas { context, _ in
            for (y, row) in pixels.enumerated() {
                for (x, code) in row.enumerated() {
                    guard let color = palette[code] else { continue }
                    let rect = CGRect(
                        x: CGFloat(x) * pixelSize,
                        y: CGFloat(y) * pixelSize,
                        width: pixelSize,
                        height: pixelSize
                    )
                    context.fill(Path(rect), with: .color(color))
                }
            }
        }
        .frame(
            width: CGFloat(climbing ? PetArt.climbWidth : PetArt.width) * pixelSize,
            height: CGFloat(climbing ? PetArt.climbHeight : PetArt.height) * pixelSize
        )
    }
}

/// A still portrait of a mascot, for the settings picker.
struct NotchPetPreview: View {
    let species: NotchPetSpecies
    var pixelSize: CGFloat = 1.5

    var body: some View {
        PetSpriteView(species: species, pose: .hang, tailPhase: 0, feetShift: 0, pixelSize: pixelSize)
    }
}

// MARK: - Motion

/// The notch outline the pet climbs, following the real NotchShape: down
/// the left wall (set in from the frame by the top corner flare), round the
/// rounded bottom-left corner, along the bottom edge, round the other corner
/// and up the right wall. In the pet window's coordinates.
private struct NotchTrack {
    var centerX: CGFloat
    var top: CGFloat = 0
    /// The shape's full frame width, flares included.
    var width: CGFloat
    var height: CGFloat
    var topRadius: CGFloat = 6
    var bottomRadius: CGFloat = 14

    private var left: CGFloat { centerX - width / 2 + topRadius }
    private var right: CGFloat { centerX + width / 2 - topRadius }
    private var bottom: CGFloat { top + height }
    private var cornerRadius: CGFloat { max(0, min(bottomRadius, height, (right - left) / 2)) }

    var wallLength: CGFloat { max(0, height - cornerRadius) }
    private var cornerLength: CGFloat { cornerRadius * .pi / 2 }
    private var bottomLength: CGFloat { max(0, right - left - cornerRadius * 2) }

    /// Where the straight bottom edge starts and ends along the outline.
    var bottomStart: CGFloat { wallLength + cornerLength }
    var bottomEnd: CGFloat { bottomStart + bottomLength }
    var bottomMiddle: CGFloat { (bottomStart + bottomEnd) / 2 }
    var length: CGFloat { (wallLength + cornerLength) * 2 + bottomLength }

    /// Where along the outline `s` sits; how far into a side wall that is
    /// (0 under the bottom edge, 1 clinging upright to a wall, in between
    /// round a corner); and whether the wall is the right one.
    func placement(at s: CGFloat) -> (point: CGPoint, wallness: Double, onRightWall: Bool) {
        let s = min(max(s, 0), length)
        let r = cornerRadius
        func ease(_ value: CGFloat) -> Double {
            let t = Double(min(max(value, 0), 1))
            return t * t * (3 - 2 * t)
        }
        func quad(_ p0: CGPoint, _ c: CGPoint, _ p2: CGPoint, _ t: CGFloat) -> CGPoint {
            let u = 1 - t
            return CGPoint(
                x: u * u * p0.x + 2 * u * t * c.x + t * t * p2.x,
                y: u * u * p0.y + 2 * u * t * c.y + t * t * p2.y
            )
        }

        let onRight = s > length / 2
        if s < wallLength {
            return (CGPoint(x: left, y: top + s), 1, false)
        }
        if s < bottomStart {
            let t = cornerLength > 0 ? (s - wallLength) / cornerLength : 1
            let point = quad(
                CGPoint(x: left, y: bottom - r),
                CGPoint(x: left, y: bottom),
                CGPoint(x: left + r, y: bottom),
                t
            )
            return (point, 1 - ease(t), false)
        }
        if s < bottomEnd {
            return (CGPoint(x: left + r + (s - bottomStart), y: bottom), 0, onRight)
        }
        if s < bottomEnd + cornerLength {
            let t = cornerLength > 0 ? (s - bottomEnd) / cornerLength : 1
            let point = quad(
                CGPoint(x: right - r, y: bottom),
                CGPoint(x: right, y: bottom),
                CGPoint(x: right, y: bottom - r),
                t
            )
            return (point, ease(t), true)
        }
        let up = s - bottomEnd - cornerLength
        return (CGPoint(x: right, y: bottom - r - up), 1, true)
    }

    func interpolated(toward target: NotchTrack, factor: CGFloat) -> NotchTrack {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * factor }
        return NotchTrack(
            centerX: mix(centerX, target.centerX),
            top: mix(top, target.top),
            width: mix(width, target.width),
            height: mix(height, target.height),
            topRadius: mix(topRadius, target.topRadius),
            bottomRadius: mix(bottomRadius, target.bottomRadius)
        )
    }
}

/// Keeps the monkey's state between frames. A reference type so the
/// per-frame update doesn't invalidate SwiftUI state on every tick.
private final class MonkeyBrain {
    struct Frame {
        var point: CGPoint
        /// Lean while hanging under the edge (degrees).
        var swing: Double
        /// 0 hanging under the bottom edge, 1 clinging upright to a wall.
        var wallness: Double
        var onRightWall: Bool
        /// Small up-and-down bob while climbing a wall (points).
        var bob: CGFloat
        var pose: PetPose
        var tailPhase: Int
        var feetShift: Int
        var item: HeldItemState = .full
        var mouthOpen = false
        /// Progress through the "?" after a meal, 0 to 1.
        var thinking: Double?
        /// Seconds since each bite, while its crumbs are still falling.
        var crumbAges: [Double] = []
    }

    /// The snack break at the top of a wall: raise the snack to the
    /// mouth, bite, chew, lower it, twice; think for a second; then reach
    /// behind the back for a new one. Seconds from the start.
    private enum MealTiming {
        static let bites: [Double] = [0.4, 2.7]
        static let lift = 0.5
        static let open = 0.4
        static let chew = 0.8
        static let lower = 0.5
        static var biteDuration: Double { lift + open + chew + lower }
        static let thinkStart = 5.1
        static let thinkEnd = 6.1
        static let reach = 0.4
        static let pull = 0.55
        static var reachEnd: Double { thinkEnd + reach }
        static var pullStart: Double { reachEnd + 0.15 }
        static var pullEnd: Double { pullStart + pull }
        static var end: Double { pullEnd + 0.25 }
        static let crumbLife = 0.7
    }

    private var track: NotchTrack?
    private var s: CGFloat = 0
    private var velocity: CGFloat = 0
    private var target: CGFloat = 0
    private var travelled: CGFloat = 0
    private var lastDate: Date?
    private var nextDecision = Date().addingTimeInterval(2)
    private var sleepUntil: Date?
    private var patrolForward = true
    private var wasOpen = false
    private var nextBlink = Date().addingTimeInterval(3)
    private var mealStart: Date?
    private var lastMealEnd = Date.distantPast
    /// Eat once the current target (a wall top) is reached.
    private var mealOnArrival = false
    private static let wallTop: CGFloat = 4

    func advance(to date: Date, goal: NotchTrack, isOpen: Bool, isPlaying: Bool, speed: Double = 1, rides: Bool = false) -> Frame {
        let dt = CGFloat(min(max(date.timeIntervalSince(lastDate ?? date), 0), 0.1))
        lastDate = date

        var current: NotchTrack
        if let track {
            // Ride the outline as the notch grows or shrinks, keeping the
            // same relative spot along it.
            current = track.interpolated(toward: goal, factor: min(1, dt * 9))
            let ratio = track.length > 0 ? current.length / track.length : 1
            s *= ratio
            target *= ratio
        } else {
            current = goal
            s = goal.bottomMiddle
            target = s
        }
        track = current

        decide(at: date, track: current, isOpen: isOpen, isPlaying: isPlaying)

        // Chase the target with eased acceleration and braking.
        let maxSpeed: CGFloat = (isOpen ? 150 : 45) * CGFloat(min(max(speed, 0.25), 4))
        let desired = max(-maxSpeed, min(maxSpeed, (target - s) * 3))
        velocity += (desired - velocity) * min(1, dt * 7)
        s = min(max(s + velocity * dt, 0), current.length)
        travelled += abs(velocity * dt)

        let moving = abs(velocity) > 6 && mealStart == nil
        let pose: PetPose
        if let sleepUntil, date < sleepUntil {
            pose = .sleep
        } else if moving && !rides {
            // Swap hands every few points travelled.
            pose = .reach(leftPawUp: Int(travelled / 7) % 2 == 0)
        } else if date >= nextBlink {
            pose = .blink
            if date >= nextBlink.addingTimeInterval(0.15) {
                nextBlink = date.addingTimeInterval(Double.random(in: 2.5...6))
            }
        } else {
            pose = .hang
        }

        let t = date.timeIntervalSinceReferenceDate
        let feetShift: Int
        if moving {
            feetShift = Int(travelled / 7) % 2 == 0 ? 1 : -1
        } else if isPlaying && pose != .sleep {
            feetShift = sin(t * 7) > 0 ? 1 : -1
        } else {
            feetShift = 0
        }

        let placement = current.placement(at: s)
        var meal = (item: HeldItemState.full, mouthOpen: false, thinking: Double?.none, crumbAges: [Double]())
        if let mealStart {
            meal = mealLook(elapsed: date.timeIntervalSince(mealStart))
        }
        // A gentle swing while hanging still, livelier to music, and a lean
        // against the direction of travel while moving.
        let swing: Double
        if pose == .sleep {
            swing = sin(t * 0.9) * 1.5
        } else if moving {
            swing = Double(-velocity / maxSpeed) * 8
        } else {
            swing = isPlaying ? sin(t * 7) * 5 : sin(t * 1.7) * 3
        }

        // Climbing a wall: a little hitch up and down with each pull.
        // A rider glides instead.
        let bob: CGFloat = moving && !rides ? CGFloat(sin(Double(travelled) / 7 * .pi)) * 1.5 : 0

        return Frame(
            point: placement.point,
            swing: swing,
            wallness: placement.wallness,
            onRightWall: placement.onRightWall,
            bob: bob,
            pose: pose,
            tailPhase: Int(t * 2.6) % 2,
            feetShift: feetShift,
            item: meal.item,
            mouthOpen: meal.mouthOpen,
            thinking: meal.thinking,
            crumbAges: meal.crumbAges
        )
    }

    private func mealLook(elapsed e: Double) -> (item: HeldItemState, mouthOpen: Bool, thinking: Double?, crumbAges: [Double]) {
        func ease(_ value: Double) -> Double {
            let t = min(max(value, 0), 1)
            return t * t * (3 - 2 * t)
        }
        let foods: [(before: HeldFood, after: HeldFood)] = [(.full, .half), (.half, .none)]

        var item = HeldItemState.held(.full)
        var mouthOpen = false
        var crumbAges: [Double] = []
        for (index, bite) in MealTiming.bites.enumerated() {
            let food = foods[index]
            let local = e - bite
            let bitten = MealTiming.lift + MealTiming.open
            if local >= 0 {
                item = .held(food.after)
            } else {
                continue
            }
            if local < MealTiming.lift {
                item = .lifted(food.before, ease(local / MealTiming.lift))
            } else if local < bitten {
                // Jaws open wide over the snack...
                item = .lifted(food.before, 1)
                mouthOpen = local > MealTiming.lift + 0.1
            } else if local < bitten + MealTiming.chew {
                // ...snap shut, and chew.
                item = .lifted(food.after, 1)
                let chew = local - bitten
                mouthOpen = chew > 0.15 && Int((chew - 0.15) / 0.13) % 2 == 0
            } else if local < MealTiming.biteDuration {
                let lowering = (local - bitten - MealTiming.chew) / MealTiming.lower
                item = .lifted(food.after, 1 - ease(lowering))
            }
            let age = local - bitten
            if age >= 0, age < MealTiming.crumbLife { crumbAges.append(age) }
        }

        if e >= MealTiming.thinkEnd {
            if e < MealTiming.reachEnd {
                item = .reaching(ease((e - MealTiming.thinkEnd) / MealTiming.reach))
            } else if e < MealTiming.pullStart {
                item = .reaching(1)
            } else if e < MealTiming.pullEnd {
                item = .pulling(1 - ease((e - MealTiming.pullStart) / MealTiming.pull))
            } else {
                item = .held(.full)
            }
        }

        var thinking: Double?
        if e >= MealTiming.thinkStart, e < MealTiming.thinkEnd {
            thinking = (e - MealTiming.thinkStart) / (MealTiming.thinkEnd - MealTiming.thinkStart)
        }
        return (item, mouthOpen, thinking, crumbAges)
    }

    private func startMeal(at date: Date) {
        mealStart = date
        mealOnArrival = false
        target = s
    }

    private func decide(at date: Date, track: NotchTrack, isOpen: Bool, isPlaying: Bool) {
        let wallTop = Self.wallTop

        // Busy eating: stay put until the meal is over.
        if let mealStart {
            guard date.timeIntervalSince(mealStart) >= MealTiming.end else { return }
            self.mealStart = nil
            lastMealEnd = date
            nextDecision = date.addingTimeInterval(Double.random(in: 2...5))
        }

        if isOpen {
            // Excited: scramble round the whole outline, end to end, and
            // now and then stop for a snack at the top of a wall.
            wasOpen = true
            sleepUntil = nil
            mealOnArrival = false
            let end = patrolForward ? track.length - wallTop : wallTop
            if abs(end - s) < 6 {
                patrolForward.toggle()
                // Snack at every wall top, with a short break between meals.
                if date.timeIntervalSince(lastMealEnd) > 6 {
                    startMeal(at: date)
                    return
                }
            }
            target = patrolForward ? track.length - wallTop : wallTop
            return
        }

        if wasOpen {
            // The notch closed: settle back under the middle of the edge.
            wasOpen = false
            target = track.bottomMiddle
            nextDecision = date.addingTimeInterval(3)
            return
        }

        if let sleepUntil {
            if date < sleepUntil { return }
            self.sleepUntil = nil
        }
        if mealOnArrival, abs(target - s) < 2, abs(velocity) < 6 {
            startMeal(at: date)
            return
        }
        guard date >= nextDecision, abs(target - s) < 2 else { return }

        let bottomStart = track.bottomStart + 8
        let bottomEnd = max(bottomStart, track.bottomEnd - 8)
        switch Int.random(in: 0..<10) {
        case 0..<5:
            target = CGFloat.random(in: bottomStart...bottomEnd)
        case 5..<8:
            // Climb a side wall; usually all the way up for a snack.
            if Int.random(in: 0..<4) == 0 {
                target = Bool.random() ? track.wallLength * 0.35 : track.length - track.wallLength * 0.35
            } else {
                target = Bool.random() ? wallTop : track.length - wallTop
                mealOnArrival = true
            }
        case 8 where !isPlaying:
            sleepUntil = date.addingTimeInterval(Double.random(in: 8...18))
        default:
            break
        }
        nextDecision = date.addingTimeInterval(Double.random(in: 3...8))
    }
}

// MARK: - Layer

/// Everything drawn in the pet window: the monkey on the notch outline.
struct NotchPetLayer: View {
    @ObservedObject var vm: DynamicIslandViewModel
    @ObservedObject private var coordinator = DynamicIslandViewCoordinator.shared
    @ObservedObject private var lockScreenManager = LockScreenManager.shared
    @ObservedObject private var musicManager = MusicManager.shared
    @ObservedObject private var shape = NotchShapeTracker.shared
    @Default(.showNotchPet) private var showNotchPet
    @Default(.notchPetSpecies) private var species
    @Default(.notchPetSpeed) private var petSpeed
    @State private var brain = MonkeyBrain()

    @Default(.notchPetSize) private var petSize

    /// Points per art pixel. Kept to half-point steps so each art pixel
    /// covers whole device pixels on Retina and the edges stay crisp.
    private var pixelSize: CGFloat {
        CGFloat((min(max(petSize, 0.5), 2.5) * 2).rounded() / 2)
    }

    private var isVisible: Bool {
        showNotchPet
            && vm.closedNotchSize.width > 0
            && !vm.hideOnClosed
            && !lockScreenManager.isLocked
            && !(vm.notchState == .closed && (coordinator.sneakPeek.show || coordinator.expandingView.show))
    }

    var body: some View {
        GeometryReader { geometry in
            if isVisible {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    let frame = brain.advance(
                        to: context.date,
                        goal: goalTrack(in: geometry.size),
                        isOpen: vm.notchState == .open,
                        isPlaying: musicManager.isPlaying,
                        speed: petSpeed,
                        rides: species.art.rides
                    )
                    sprite(frame)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: isVisible)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func goalTrack(in size: CGSize) -> NotchTrack {
        // The measured black shape, placed in this window: both windows are
        // centred on the same screen and this one starts at its top edge.
        let measured = shape.shapeFrame
        if measured.width > 0, measured.height > 0, shape.windowSize.width > 0 {
            return NotchTrack(
                centerX: size.width / 2 + (measured.midX - shape.windowSize.width / 2),
                top: max(0, measured.minY - shape.topBleed),
                width: measured.width,
                height: measured.height,
                topRadius: shape.topRadius,
                bottomRadius: shape.bottomRadius
            )
        }
        let isOpen = vm.notchState == .open
        let width = isOpen ? vm.notchSize.width : vm.closedNotchSize.width
        let height = isOpen ? vm.notchSize.height : vm.effectiveClosedNotchHeight
        return NotchTrack(centerX: size.width / 2, width: width, height: height)
    }

    /// Hanging under the bottom edge and clinging upright to a wall are two
    /// different drawings; round a corner the one fades into the other.
    private func sprite(_ frame: MonkeyBrain.Frame) -> some View {
        ZStack {
            if frame.wallness < 0.999 {
                hangingSprite(frame)
                    .opacity(1 - frame.wallness)
            }
            if frame.wallness > 0.001 {
                climbingSprite(frame)
                    .opacity(frame.wallness)
            }
        }
    }

    private func hangingSprite(_ frame: MonkeyBrain.Frame) -> some View {
        let pixel = pixelSize
        let spriteWidth = CGFloat(PetArt.width) * pixel
        let spriteHeight = CGFloat(PetArt.height) * pixel
        // The hands (top of the body's centre line) hold the edge.
        let anchorX = PetArt.centerX / CGFloat(PetArt.width)
        return PetSpriteView(
            species: species,
            pose: frame.pose,
            tailPhase: frame.tailPhase,
            feetShift: frame.feetShift,
            pixelSize: pixel
        )
        .overlay(alignment: .topTrailing) {
            if frame.pose == .sleep {
                PetSleepZs()
                    .offset(x: 4, y: 10)
            }
        }
        .rotationEffect(.degrees(frame.swing), anchor: UnitPoint(x: anchorX, y: 0))
        .position(
            // Hands tucked a pixel behind the edge so they read as gripping it.
            x: frame.point.x + (0.5 - anchorX) * spriteWidth,
            y: frame.point.y - pixel + spriteHeight / 2
        )
    }

    /// Upright beside a side wall, the near hand gripping it and the other
    /// carrying the species' snack. On the right wall the drawing is
    /// mirrored, so the gripping hand always faces the notch.
    private func climbingSprite(_ frame: MonkeyBrain.Frame) -> some View {
        let pixel = pixelSize
        let spriteWidth = CGFloat(PetArt.climbWidth) * pixel
        let spriteHeight = CGFloat(PetArt.climbHeight) * pixel
        let handEdge = species.art.climbHandEdge * pixel
        // The hand reaches a pixel round the wall's edge.
        let left = frame.onRightWall
            ? frame.point.x - pixel - (spriteWidth - handEdge)
            : frame.point.x + pixel - handEdge
        let top = frame.point.y - pixel * 2 + frame.bob
        // A point of the (unmirrored) climbing canvas, on screen.
        func screen(column: CGFloat, row: CGFloat) -> CGPoint {
            CGPoint(
                x: frame.onRightWall ? left + spriteWidth - column * pixel : left + column * pixel,
                y: top + row * pixel
            )
        }
        let art = species.art
        return ZStack {
            PetSpriteView(
                species: species,
                pose: frame.pose == .sleep || frame.pose == .blink ? frame.pose : .hang,
                climbing: true,
                item: frame.item,
                mouthOpen: frame.mouthOpen,
                tailPhase: frame.tailPhase,
                feetShift: frame.feetShift,
                pixelSize: pixel
            )
            .overlay(alignment: .topTrailing) {
                if frame.pose == .sleep {
                    PetSleepZs()
                        .offset(x: -2, y: 10)
                }
            }
            .scaleEffect(x: frame.onRightWall ? -1 : 1, y: 1)
            .position(x: left + spriteWidth / 2, y: top + spriteHeight / 2)

            ForEach(Array(frame.crumbAges.enumerated()), id: \.offset) { _, age in
                PetCrumbs(
                    age: age,
                    color: art.palette[art.crumb] ?? .white,
                    outward: frame.onRightWall ? 1 : -1,
                    pixel: pixel
                )
                .position(screen(column: CGFloat(PetArt.climbPad + art.leftHalf[0].count), row: CGFloat(art.mouthRow) + 0.5))
            }

            if let thinking = frame.thinking {
                // Up and out from the head, clear of the wall.
                PetQuestionMark(progress: thinking, pixel: pixel)
                    .position(screen(column: 4.5, row: 8))
            }
        }
    }
}

/// Bits of food tumbling off the bitten end. Drawn round a zero-size
/// origin at the bite.
private struct PetCrumbs: View {
    let age: Double
    let color: Color
    /// -1 to fall away to the left, 1 to the right.
    let outward: CGFloat
    let pixel: CGFloat

    private static let launches: [(dx: CGFloat, dy: CGFloat)] = [(-14, -18), (-6, -26), (4, -12), (-22, -8)]

    var body: some View {
        let t = CGFloat(age)
        let fade = max(0, 1 - age / 0.7)
        ZStack {
            ForEach(0..<Self.launches.count, id: \.self) { index in
                let launch = Self.launches[index]
                Rectangle()
                    .fill(color)
                    .frame(width: pixel, height: pixel)
                    .offset(
                        x: launch.dx * t * -outward,
                        y: launch.dy * t + 160 * t * t / 2
                    )
            }
        }
        .opacity(fade)
        .frame(width: 0, height: 0)
    }
}

/// A pixel "?" popping up while the pet wonders what to eat next.
private struct PetQuestionMark: View {
    let progress: Double
    let pixel: CGFloat

    private static let glyph = [
        ".###.",
        "#...#",
        "....#",
        "...#.",
        "..#..",
        ".....",
        "..#..",
    ]

    var body: some View {
        let width = CGFloat(Self.glyph[0].count + 2)
        let height = CGFloat(Self.glyph.count + 2)
        // Pop in, bob gently, fade at the end.
        let pop = min(1, progress / 0.15)
        let scale = 0.4 + 0.6 * (1 - pow(1 - pop, 3)) + (pop < 1 ? 0 : 0.08 * max(0, 1 - (progress - 0.15) / 0.1))
        let fade = min(1, (1 - progress) / 0.12)
        let bob = sin(progress * .pi * 4) * 1.2
        Canvas { context, _ in
            let on = Self.glyph.map { Array($0).map { $0 == "#" } }
            func fill(_ x: Int, _ y: Int, _ color: Color) {
                context.fill(
                    Path(CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)),
                    with: .color(color)
                )
            }
            // A dark outline keeps it readable over any wallpaper.
            for (y, row) in on.enumerated() {
                for (x, lit) in row.enumerated() where lit {
                    for dy in -1...1 {
                        for dx in -1...1 { fill(x + 1 + dx, y + 1 + dy, Color(white: 0.08)) }
                    }
                }
            }
            for (y, row) in on.enumerated() {
                for (x, lit) in row.enumerated() where lit { fill(x + 1, y + 1, .white) }
            }
        }
        .frame(width: width * pixel, height: height * pixel)
        .scaleEffect(scale, anchor: .bottom)
        .offset(y: -height * pixel / 2 + bob)
        .opacity(fade)
    }
}

/// Little "z"s drifting up while the monkey sleeps.
private struct PetSleepZs: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<2, id: \.self) { index in
                    let phase = (t / 2.4 + Double(index) * 0.5).truncatingRemainder(dividingBy: 1)
                    Text("z")
                        .font(.system(size: 7 + CGFloat(phase) * 3, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85 * (1 - phase)))
                        .offset(x: CGFloat(phase) * 6, y: -CGFloat(phase) * 14)
                }
            }
        }
    }
}

// MARK: - Overlay

/// Everything drawn outside the notch window: the pet, and the GitHub badge
/// beside the closed notch.
struct NotchOverlayLayer: View {
    @ObservedObject var vm: DynamicIslandViewModel
    @ObservedObject private var shape = NotchShapeTracker.shared
    @ObservedObject private var lockScreenManager = LockScreenManager.shared
    @ObservedObject private var github = GitHubPRManager.shared
    @ObservedObject private var clickup = ClickUpTaskManager.shared
    @Default(.showGitHubHomePage) private var showGitHub
    @Default(.showClickUpHomePage) private var showClickUp
    @Default(.showNotchPet) private var showNotchPet
    @Default(.notchPetSize) private var petSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            NotchPetLayer(vm: vm)
            GeometryReader { geometry in
                if showsGitHubBadge || showsClickUpBadge {
                    let origin = badgeOrigin(in: geometry.size)
                    HStack(spacing: 6) {
                        if showsGitHubBadge {
                            GitHubNotchBadge()
                                .reportsBadgeFrame(for: "github", vm: vm)
                                .transition(.opacity)
                        }
                        if showsClickUpBadge {
                            ClickUpNotchBadge()
                                .reportsBadgeFrame(for: "clickup", vm: vm)
                                .transition(.opacity)
                        }
                    }
                    .fixedSize()
                    .offset(x: origin.x, y: origin.y)
                    .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.25), value: showsGitHubBadge)
        .animation(.easeInOut(duration: 0.25), value: showsClickUpBadge)
    }

    private var badgesAllowed: Bool {
        vm.notchState == .closed && !vm.hideOnClosed && !lockScreenManager.isLocked
    }

    private var showsGitHubBadge: Bool {
        showGitHub && github.unseenCount > 0 && badgesAllowed
    }

    private var showsClickUpBadge: Bool {
        showClickUp && clickup.unseenCount > 0 && badgesAllowed
    }

    /// The badges' top-left corner: just right of the closed notch, centred
    /// in the menu bar, clear of a pet clinging to that wall.
    private func badgeOrigin(in size: CGSize) -> CGPoint {
        let center = badgeCenter(in: size)
        let badgeHalfWidth: CGFloat = 20, badgeHalfHeight: CGFloat = 9
        return CGPoint(x: center.x - badgeHalfWidth, y: center.y - badgeHalfHeight)
    }

    /// Where a lone badge's centre sits.
    private func badgeCenter(in size: CGSize) -> CGPoint {
        let measured = shape.shapeFrame
        let right: CGFloat
        if measured.width > 0, shape.windowSize.width > 0 {
            right = size.width / 2 + (measured.maxX - shape.windowSize.width / 2)
        } else {
            right = size.width / 2 + vm.closedNotchSize.width / 2
        }
        let pixel = CGFloat((min(max(petSize, 0.5), 2.5) * 2).rounded() / 2)
        let petClearance = showNotchPet ? CGFloat(PetArt.climbWidth - PetArt.climbPad) * pixel : 0
        let badgeHalfWidth: CGFloat = 20
        return CGPoint(
            x: right + petClearance + 8 + badgeHalfWidth,
            y: max(vm.effectiveClosedNotchHeight, 24) / 2
        )
    }
}

// MARK: - Notch geometry

/// Where the notch's black shape actually is, as ContentView lays it out.
/// The shape is wider than the camera housing whenever something shows in
/// the closed notch (album art, a timer...), so the pet measures it rather
/// than assuming the hardware notch. Kept out of the view model so the
/// notch itself doesn't redraw for every measurement.
final class NotchShapeTracker: ObservableObject {
    static let shared = NotchShapeTracker()

    /// The black shape's frame in the notch window, top-left origin.
    @Published var shapeFrame: CGRect = .zero
    /// The notch window's content size.
    @Published var windowSize: CGSize = .zero
    /// How far the notch window reaches above the top of the screen.
    @Published var topBleed: CGFloat = 0
    /// The shape's corner radii: the top flares and the rounded bottom.
    @Published var topRadius: CGFloat = 6
    @Published var bottomRadius: CGFloat = 14

    func update(topRadius: CGFloat, bottomRadius: CGFloat) {
        if topRadius != self.topRadius { self.topRadius = topRadius }
        if bottomRadius != self.bottomRadius { self.bottomRadius = bottomRadius }
    }

    func update(shapeFrame: CGRect) {
        guard shapeFrame != self.shapeFrame else { return }
        self.shapeFrame = shapeFrame
    }

    func update(windowSize: CGSize, topBleed: CGFloat) {
        if windowSize != self.windowSize { self.windowSize = windowSize }
        if topBleed != self.topBleed { self.topBleed = topBleed }
    }
}

// MARK: - Badge clicks

private extension View {
    /// Tells `NotchBadgeHitController` where a badge is, so a click on it
    /// opens its page: the overlay itself lets every click through.
    func reportsBadgeFrame(for page: String, vm: DynamicIslandViewModel) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            NotchBadgeHitController.shared.update(page: page, frame: frame, vm: vm)
        }
        .onDisappear {
            NotchBadgeHitController.shared.update(page: page, frame: nil, vm: vm)
        }
    }
}

/// Small clickable windows laid over the badges beside the closed notch.
/// Clicking one opens the notch on that badge's Home page.
@MainActor
final class NotchBadgeHitController {
    static let shared = NotchBadgeHitController()

    private var panels: [String: NSPanel] = [:]

    func hideAll() {
        for panel in panels.values { panel.orderOut(nil) }
    }

    /// `frame` is in the overlay strip, top-left origin; nil hides the area.
    func update(page: String, frame: CGRect?, vm: DynamicIslandViewModel) {
        guard let frame, frame.width > 0,
              let strip = NotchPetWindowController.shared.stripFrame else {
            panels[page]?.orderOut(nil)
            return
        }
        let panel = panels[page] ?? makePanel(page: page, vm: vm)
        let screenFrame = NSRect(
            x: strip.minX + frame.minX,
            y: strip.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        ).insetBy(dx: -2, dy: -2)
        if panel.frame != screenFrame { panel.setFrame(screenFrame, display: false) }
        if let level = NotchPetWindowController.shared.level {
            panel.level = NSWindow.Level(rawValue: level.rawValue + 1)
        }
        panel.orderFrontRegardless()
    }

    private func makePanel(page: String, vm: DynamicIslandViewModel) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Said outright: left to the window server, a window that draws
        // nothing lets every click through, and the badge did nothing.
        panel.ignoresMouseEvents = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = BadgeHitView { [weak vm] in
            guard let vm else { return }
            vm.requestedHomePage = page
            vm.open(target: .home)
        }
        NotchSpaceManager.shared.notchSpace.windows.insert(panel)
        panels[page] = panel
        return panel
    }

    /// An invisible view that takes the first click and shows a hand cursor.
    private final class BadgeHitView: NSView {
        let action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {}

        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }
}

// MARK: - Window

/// A transparent, click-through window over the top of the notched screen,
/// so the monkey can climb outside the notch window's own bounds.
@MainActor
final class NotchPetWindowController {
    static let shared = NotchPetWindowController()

    private var panel: NSPanel?
    private weak var viewModel: DynamicIslandViewModel?

    /// The strip's frame on screen, for laying the badges' click areas.
    var stripFrame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }
    var level: NSWindow.Level? { panel?.level }

    /// Tall enough for the tallest open notch plus a hanging monkey.
    private static let stripHeight: CGFloat = 480

    /// Places the pet strip over `screen`, above `notchWindow`. Only screens
    /// with a camera notch get one: the monkey needs a notch to hang from.
    func place(on screen: NSScreen, above notchWindow: NSWindow, viewModel: DynamicIslandViewModel) {
        guard screen.safeAreaInsets.top > 0 else {
            // Moved to a screen without a notch (an external display): take
            // the strip and the badges' click areas away from the old one,
            // or they keep catching clicks over a notch no longer in use.
            // Only when it is this notch's strip: with a notch on every
            // display, the external one's must not hide the built-in one's.
            if self.viewModel === viewModel {
                panel?.orderOut(nil)
                NotchBadgeHitController.shared.hideAll()
            }
            return
        }

        let panel = self.panel ?? makePanel()
        if self.viewModel !== viewModel {
            self.viewModel = viewModel
            let host = NSHostingView(rootView: NotchOverlayLayer(vm: viewModel))
            host.sizingOptions = []
            panel.contentView = host
        }

        let frame = NSRect(
            x: screen.frame.minX,
            y: screen.frame.maxY - Self.stripHeight,
            width: screen.frame.width,
            height: Self.stripHeight
        )
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.level = NSWindow.Level(rawValue: notchWindow.level.rawValue + 1)
        panel.orderFrontRegardless()
        NotchSpaceManager.shared.notchSpace.windows.insert(panel)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        self.panel = panel
        return panel
    }
}


