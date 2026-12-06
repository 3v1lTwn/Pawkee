import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum SpriteSheetLayout: String, CaseIterable, Codable, Sendable, Identifiable {
    case grid4x2
    case grid4x3
    case grid4x4
    case grid4x5
    case grid3x2
    case grid2x2

    public var id: String { rawValue }

    public var columns: Int {
        switch self {
        case .grid4x2, .grid4x3, .grid4x4, .grid4x5: return 4
        case .grid3x2: return 3
        case .grid2x2: return 2
        }
    }

    public var rows: Int {
        switch self {
        case .grid4x5: return 5
        case .grid4x4: return 4
        case .grid4x3: return 3
        case .grid4x2, .grid3x2, .grid2x2: return 2
        }
    }

    public var displayName: String {
        switch self {
        case .grid4x5: return "4×5 (20 Poses — Director's Cut)"
        case .grid4x4: return "4×4 (16 Poses — Ultra)"
        case .grid4x3: return "4×3 (12 Poses — Cinema)"
        case .grid4x2: return "4×2 (8 Poses — Smooth Walk)"
        case .grid3x2: return "3×2 (6 Poses)"
        case .grid2x2: return "2×2 (4 Poses)"
        }
    }

    /// Recommended output aspect ratio and pose breakdown shown in Studio UI.
    public var poseSummary: String {
        switch self {
        case .grid4x5:
            return "4:5 portrait • 4 Walk, 4 Run, Jump, Pounce, Climb, Held, Idle, Alert, Groom, Stretch, Happy, Purr, Eat, Sleep"
        case .grid4x4:
            return "1:1 square • 4 Walk, 4 Run, Jump, Pounce, Climb, Alert, Idle, Happy, Eat, Sleep"
        case .grid4x3:
            return "4:3 landscape • 4 Walk, 2 Run, Jump, Alert, Idle, Happy, Eat, Sleep"
        case .grid4x2:
            return "16:9 landscape • 4 Walk, Idle, Happy, Eat, Sleep"
        case .grid3x2:
            return "16:9 landscape • Idle, 2 Walk, Happy, Eat, Sleep"
        case .grid2x2:
            return "1:1 square • Idle, 2 Walk, Sleep"
        }
    }

    /// Ordered row-by-row from top-left to bottom-right.
    public var posesInOrder: [PetPose] {
        switch self {
        case .grid4x2:
            return [.walk1, .walk2, .walk3, .walk4, .idle, .happy, .petted, .sleeping]
        case .grid4x3:
            return [
                .walk1, .walk2, .walk3, .walk4,
                .run1, .run2, .jump, .idle2,
                .idle, .happy, .petted, .sleeping
            ]
        case .grid4x4:
            return [
                .walk1, .walk2, .walk3, .walk4,
                .run1, .run2, .run3, .run4,
                .jump, .pounce, .climb, .idle2,
                .idle, .happy, .petted, .sleeping
            ]
        case .grid4x5:
            return [
                .walk1, .walk2, .walk3, .walk4,
                .run1, .run2, .run3, .run4,
                .jump, .pounce, .climb, .dragged,
                .idle, .idle2, .groom, .stretch,
                .happy, .love, .petted, .sleeping
            ]
        case .grid3x2:
            return [.idle, .walk1, .walk2, .happy, .petted, .sleeping]
        case .grid2x2:
            return [.idle, .walk1, .walk2, .sleeping]
        }
    }
}

public enum PetCharacterStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case photorealistic
    case studio3D
    case pixelArt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .photorealistic: return "Photorealistic"
        case .studio3D: return "3D Character"
        case .pixelArt: return "Pixel Art"
        }
    }
}

/// Generates copy-ready prompts that users can paste into Gemini, ChatGPT, Claude, or any AI image generator
/// along with their pet photo to produce a clean, full-body multi-pose sprite sheet.
public enum SpriteSheetPromptBuilder {
    public static func prompt(
        style: PetCharacterStyle = .photorealistic,
        layout: SpriteSheetLayout = .grid4x3
    ) -> String {
        let styleDescription: String
        switch style {
        case .photorealistic:
            styleDescription = "ultra-realistic real-life studio photograph (NOT cartoon, NOT 3D render, NOT illustration), preserving exact real fur/feather texture, breed, markings, colors, eye color, and face"
        case .studio3D:
            styleDescription = "high-end Pixar-style 3D animated character with realistic soft fur/feather detail and warm studio lighting, faithfully matching the exact breed, markings, colors, and face of my pet"
        case .pixelArt:
            styleDescription = "crisp high-detail 64-bit pixel art desktop pet sprite with clean edges, faithfully matching the exact breed, markings, colors, and face of my pet"
        }

        let gridSpec: String
        switch layout {
        case .grid4x2:
            gridSpec = """
            Arrange exactly 8 equal-sized poses in a clean 4 columns × 2 rows grid (16:9 landscape aspect ratio).
            Keep the exact same camera angle (strict side profile facing RIGHT for all walking frames), exact same body scale, and consistent invisible floor baseline across every cell:
            - Row 1, Col 1 (Walk Contact A): Full side-profile walk cycle frame 1 facing RIGHT — front-right leg reaching forward, back-left leg pushing off behind, natural relaxed stride.
            - Row 1, Col 2 (Walk Passing A): Full side-profile walk cycle frame 2 facing RIGHT — mid-stance passing phase with weight centered over supporting legs, front and back legs crossing smoothly under the body.
            - Row 1, Col 3 (Walk Contact B): Full side-profile walk cycle frame 3 facing RIGHT — opposite extended stride with front-left leg reaching forward and back-right leg pushing off behind.
            - Row 1, Col 4 (Walk Passing B): Full side-profile walk cycle frame 4 facing RIGHT — opposite mid-stance passing phase with legs gathered smoothly beneath the body before the next step.
            - Row 2, Col 1 (Idle): Standing or sitting calmly alert, facing RIGHT, full body visible.
            - Row 2, Col 2 (Play / Happy): Playful excited pose facing RIGHT — joyfully hopping or batting playfully with a raised front paw, ears perked up (do NOT draw a ball, only the pet).
            - Row 2, Col 3 (Eat / Treat): Happily eating/nibbling on the ground facing RIGHT — head lowered slightly, contented happy eyes (do NOT draw a bowl or food prop, only the pet).
            - Row 2, Col 4 (Sleeping): Curled up peacefully asleep on the floor, eyes closed, facing RIGHT.
            """
        case .grid4x3:
            gridSpec = """
            Arrange exactly 12 equal-sized poses in a clean 4 columns × 3 rows grid (4:3 landscape aspect ratio).
            Keep the exact same camera angle (strict side profile facing RIGHT for all locomotion frames), exact same body scale, and consistent invisible floor baseline across every cell:
            - Row 1, Col 1 (Walk Contact A): Side-profile walk frame 1 facing RIGHT — front-right leg reaching forward, back-left leg pushing off behind.
            - Row 1, Col 2 (Walk Passing A): Side-profile walk frame 2 facing RIGHT — mid-stance passing phase, legs crossing beneath torso, body slightly lowered.
            - Row 1, Col 3 (Walk Contact B): Side-profile walk frame 3 facing RIGHT — opposite stride, front-left leg reaching forward, back-right leg pushing off behind.
            - Row 1, Col 4 (Walk Passing B): Side-profile walk frame 4 facing RIGHT — opposite mid-stance passing phase, legs gathered beneath torso.
            - Row 2, Col 1 (Run Extended): Side-profile fast run/trot frame 1 facing RIGHT — body stretched forward energetically, front legs reaching out, hind legs kicking back.
            - Row 2, Col 2 (Run Gathered): Side-profile fast run/trot frame 2 facing RIGHT — airborne gathered suspension phase, legs tucked beneath body mid-gallop.
            - Row 2, Col 3 (Jump / Mid-Air): Playful mid-air leap/pounce facing RIGHT, all paws lifted off the ground, tail extended for balance.
            - Row 2, Col 4 (Idle Alert): Standing/sitting calmly facing RIGHT with head tilted slightly curiously or looking slightly toward viewer.
            - Row 3, Col 1 (Idle): Standing or sitting calmly alert, facing RIGHT, full body visible.
            - Row 3, Col 2 (Play / Happy): Playful excited pose facing RIGHT — joyfully batting with a raised front paw, ears perked up (do NOT draw a ball, only the pet).
            - Row 3, Col 3 (Eat / Treat): Happily eating/nibbling on the ground facing RIGHT — head lowered slightly, contented happy eyes (do NOT draw a bowl or food prop, only the pet).
            - Row 3, Col 4 (Sleeping): Curled up peacefully asleep on the floor, eyes closed, facing RIGHT.
            """
        case .grid4x4:
            gridSpec = """
            Arrange exactly 16 equal-sized poses in a clean 4 columns × 4 rows grid (1:1 square aspect ratio, high resolution).
            Keep the exact same camera angle (strict side profile facing RIGHT for all locomotion frames), exact same body scale, and consistent invisible floor baseline across every cell:
            - Row 1, Col 1 (Walk Contact A): Side-profile walk frame 1 facing RIGHT — front-right leg reaching forward, back-left leg pushing off behind, natural relaxed stride.
            - Row 1, Col 2 (Walk Passing A): Side-profile walk frame 2 facing RIGHT — mid-stance passing phase, legs crossing smoothly beneath torso, body slightly lowered.
            - Row 1, Col 3 (Walk Contact B): Side-profile walk frame 3 facing RIGHT — opposite extended stride, front-left leg reaching forward, back-right leg pushing off behind.
            - Row 1, Col 4 (Walk Passing B): Side-profile walk frame 4 facing RIGHT — opposite mid-stance passing phase, legs gathered smoothly beneath torso.
            - Row 2, Col 1 (Run Reach): Side-profile fast sprint frame 1 facing RIGHT — front paws reaching far forward to catch the ground, hind legs beginning to drive.
            - Row 2, Col 2 (Run Extended): Side-profile fast sprint frame 2 facing RIGHT — full stretched gallop, front legs extended ahead and hind legs kicking strongly behind.
            - Row 2, Col 3 (Run Gathered): Side-profile fast sprint frame 3 facing RIGHT — mid-air gathered suspension phase, all legs tucked compactly beneath the torso.
            - Row 2, Col 4 (Run Push-Off): Side-profile fast sprint frame 4 facing RIGHT — hind paws pushing off forcefully, chest lifting forward into the next bound.
            - Row 3, Col 1 (Jump / Mid-Air): Playful mid-air leap facing RIGHT — all four paws lifted cleanly off the ground, body arcing gracefully, tail extended behind for balance.
            - Row 3, Col 2 (Pounce / Swat): Playful laser/toy pounce facing RIGHT — hind legs crouched or springing forward, one front paw raised high swatting playfully ahead, ears perked forward (do NOT draw a toy or laser dot).
            - Row 3, Col 3 (Climb): Climbing upward facing RIGHT/upward — body angled vertically against an invisible wall on the right, front paws reaching up and hind paws gripping below (do NOT draw a wall or post).
            - Row 3, Col 4 (Idle Alert): Standing or sitting calmly facing RIGHT with head tilted slightly curiously, bright alert eyes and perked ears.
            - Row 4, Col 1 (Idle): Standing or sitting calmly relaxed, facing RIGHT, full body visible with clear head and neck silhouette.
            - Row 4, Col 2 (Play / Happy): Joyful excited pose facing RIGHT — happy bright expression, playful hop or raised front paw, ears perked up (do NOT draw any ball or toy).
            - Row 4, Col 3 (Eat / Treat): Happily eating/nibbling on the ground facing RIGHT — head lowered slightly, contented happy eyes (do NOT draw a bowl or food prop).
            - Row 4, Col 4 (Sleeping): Curled up peacefully asleep on the floor, eyes gently closed, facing RIGHT.
            """
        case .grid4x5:
            gridSpec = """
            Arrange exactly 20 equal-sized poses in a clean 4 columns × 5 rows grid (4:5 portrait aspect ratio, high resolution).
            Keep the exact same camera angle (strict side profile facing RIGHT for all locomotion frames), exact same body scale, and consistent invisible floor baseline across every cell:
            - Row 1, Col 1 (Walk Contact A): Side-profile walk frame 1 facing RIGHT — front-right leg reaching forward, back-left leg pushing off behind, natural relaxed stride.
            - Row 1, Col 2 (Walk Passing A): Side-profile walk frame 2 facing RIGHT — mid-stance passing phase, legs crossing smoothly beneath torso, body slightly lowered.
            - Row 1, Col 3 (Walk Contact B): Side-profile walk frame 3 facing RIGHT — opposite extended stride, front-left leg reaching forward, back-right leg pushing off behind.
            - Row 1, Col 4 (Walk Passing B): Side-profile walk frame 4 facing RIGHT — opposite mid-stance passing phase, legs gathered smoothly beneath torso.
            - Row 2, Col 1 (Run Reach): Side-profile fast sprint frame 1 facing RIGHT — front paws reaching far forward to catch the ground, hind legs beginning to drive.
            - Row 2, Col 2 (Run Extended): Side-profile fast sprint frame 2 facing RIGHT — full stretched gallop, front legs extended ahead and hind legs kicking strongly behind.
            - Row 2, Col 3 (Run Gathered): Side-profile fast sprint frame 3 facing RIGHT — mid-air gathered suspension phase, all legs tucked compactly beneath the torso.
            - Row 2, Col 4 (Run Push-Off): Side-profile fast sprint frame 4 facing RIGHT — hind paws pushing off forcefully, chest lifting forward into the next bound.
            - Row 3, Col 1 (Jump / Mid-Air): Playful mid-air leap facing RIGHT — all four paws lifted cleanly off the ground, body arcing gracefully, tail extended behind for balance.
            - Row 3, Col 2 (Pounce / Swat): Playful laser/toy pounce facing RIGHT — hind legs springing forward, one front paw raised high swatting playfully ahead, ears perked forward (do NOT draw a toy or laser dot).
            - Row 3, Col 3 (Climb): Climbing upward facing RIGHT/upward — body angled vertically against an invisible wall on the right, front paws reaching up and hind paws gripping below (do NOT draw a wall or post).
            - Row 3, Col 4 (Held / Dangling): Gently picked up and dangling loosely in mid-air facing RIGHT — body relaxed vertically with paws hanging down softly and curious expression (do NOT draw any hands).
            - Row 4, Col 1 (Idle): Standing or sitting calmly relaxed, facing RIGHT, full body visible with clear head and neck silhouette.
            - Row 4, Col 2 (Idle Alert): Standing or sitting calmly facing RIGHT with head tilted slightly curiously, bright alert eyes and perked ears.
            - Row 4, Col 3 (Grooming): Sitting calmly facing RIGHT, gently lifting one front paw to groom/lick it, relaxed cozy posture.
            - Row 4, Col 4 (Stretch): Classic cozy front-bow stretch facing RIGHT — front paws extended forward low to the floor, chest dipped, back gently arched, hindquarters raised slightly on the left.
            - Row 5, Col 1 (Play / Happy): Joyful excited pose facing RIGHT — happy bright expression, playful hop or raised front paw, ears perked up (do NOT draw any ball or toy).
            - Row 5, Col 2 (Purr / Love): Blissful purring pose facing RIGHT — sitting/leaning affectionately with happy squinty closed eyes and content smile, enjoying being petted (do NOT draw hearts or hands).
            - Row 5, Col 3 (Eat / Treat): Happily eating/nibbling on the ground facing RIGHT — head lowered slightly, contented happy eyes (do NOT draw a bowl or food prop).
            - Row 5, Col 4 (Sleeping): Curled up peacefully asleep on the floor, eyes gently closed, facing RIGHT.
            """
        case .grid3x2:
            gridSpec = """
            Arrange exactly 6 equal-sized poses in a clean 3 columns × 2 rows grid (16:9 landscape aspect ratio):
            - Top-Left (Row 1, Col 1): Standing or sitting calmly alert, facing RIGHT, full body visible.
            - Top-Center (Row 1, Col 2): Mid-stride walking/trotting to the RIGHT (front-right leg forward, back-left leg extended), side profile.
            - Top-Right (Row 1, Col 3): Opposite walking/trotting stride to the RIGHT (front-left leg forward, back-right leg extended), side profile.
            - Bottom-Left (Row 2, Col 1): Playful excited pose facing RIGHT — joyfully hopping or batting playfully with a raised front paw as if chasing a ball, ears perked up (do NOT draw a ball, only the pet).
            - Bottom-Center (Row 2, Col 2): Happily eating/nibbling a treat on the ground facing RIGHT — head lowered slightly, contented happy eyes, enjoying food (do NOT draw a bowl or food prop, only the pet).
            - Bottom-Right (Row 2, Col 3): Curled up peacefully asleep on the floor, eyes closed, facing RIGHT.
            """
        case .grid2x2:
            gridSpec = """
            Arrange exactly 4 equal-sized poses in a clean 2 columns × 2 rows grid (1:1 square aspect ratio):
            - Top-Left: Standing or sitting calmly alert, facing RIGHT, full body visible.
            - Top-Right: Mid-stride walking to the RIGHT (front-right leg forward, back-left leg extended), side profile.
            - Bottom-Left: Opposite walking stride to the RIGHT (front-left leg forward, back-right leg extended), side profile.
            - Bottom-Right: Curled up peacefully asleep on the floor, eyes closed, facing RIGHT.
            """
        }

        return """
        Turn my pet in this photo into a desktop companion sprite sheet in \(styleDescription).

        IMPORTANT RULES:
        1. Even if my reference photo is cropped or only shows part of my pet, reconstruct the COMPLETE full body from head/ears to paws/feet and tail naturally — never crop ears, paws, or tail at cell edges.
        2. Keep the exact same pet identity, head-to-body proportions, and consistent physical size across every cell, facing RIGHT (head on the right, tail on the left) on a consistent invisible floor baseline so animation frames never grow, shrink, or flip direction.
        3. Accessory-ready clean silhouette: do NOT draw any collars, bow ties, hats, glasses, harnesses, toys, balls, food bowls, hands, or props on or around the pet. Keep the head, ears, eyes, and neck clearly unobstructed (keep the tail naturally behind/below ear height so it never overlaps the face or head).
        4. Pure flat solid white background (#FFFFFF) everywhere — NO grid lines, NO borders, NO frames, NO text labels, NO numbers, NO floor/contact shadows, NO reflections, NO props.
        5. Center each pose inside its equal-sized invisible grid cell with generous (~12-15%) clean white breathing room on all four sides so poses never touch or overlap each other.

        \(gridSpec)
        """
    }
}

public enum SpriteSheetError: Error, LocalizedError, Equatable {
    case unreadableImage
    case slicingFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "Could not read the sprite sheet image. Please choose a valid PNG, JPG, HEIC, or WebP file."
        case .slicingFailed:
            return "Failed to slice the sprite sheet into individual poses."
        }
    }
}

public struct SlicedSpriteSheet: Sendable {
    public let poses: [PetPose: Data]
    public let idlePNGData: Data

    public init(poses: [PetPose: Data], idlePNGData: Data) {
        self.poses = poses
        self.idlePNGData = idlePNGData
    }
}

/// Slices a grid-arranged multi-pose sprite sheet (4×5, 4×4, 4×3, 4×2, 3×2, or 2×2) into individual transparent PNG poses
/// using Apple Vision background removal on each cell, preserving consistent body scale across all frames.
public struct SpriteSheetSlicer: Sendable {
    private let processor: PetImageProcessor

    public init(maxDimension: CGFloat = 512) {
        self.processor = PetImageProcessor(maxDimension: maxDimension)
    }

    public func slice(
        imageData: Data,
        layout: SpriteSheetLayout,
        removeBackground: Bool = true
    ) throws -> SlicedSpriteSheet {
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let cgImage = decodeFullImage(from: source)
        else {
            throw SpriteSheetError.unreadableImage
        }

        let cols = layout.columns
        let rows = layout.rows
        let cellW = CGFloat(cgImage.width) / CGFloat(cols)
        let cellH = CGFloat(cgImage.height) / CGFloat(rows)
        guard cellW >= 16, cellH >= 16 else {
            throw SpriteSheetError.slicingFailed
        }

        // Small 3% inset avoids accidental thin borders or divider lines drawn by AI generators
        let insetX = floor(cellW * 0.03)
        let insetY = floor(cellH * 0.03)

        let orderedPoses = layout.posesInOrder
        var extractedCells: [(pose: PetPose, image: CGImage, backgroundRemoved: Bool)] = []
        var cleanMaxSide: CGFloat = 0
        var fallbackMaxSide: CGFloat = 0

        for row in 0..<rows {
            for col in 0..<cols {
                let index = row * cols + col
                guard index < orderedPoses.count else { continue }
                let pose = orderedPoses[index]

                // CGImage.cropping(to:) uses top-left origin: row 0 is the top row!
                let cropRect = CGRect(
                    x: floor(CGFloat(col) * cellW) + insetX,
                    y: floor(CGFloat(row) * cellH) + insetY,
                    width: max(8, floor(cellW) - insetX * 2),
                    height: max(8, floor(cellH) - insetY * 2)
                )

                guard let cellCG = cgImage.cropping(to: cropRect),
                      let cellRawPNG = encodePNG(cellCG)
                else {
                    continue
                }

                let extracted = try processor.extractTrimmedForeground(
                    imageData: cellRawPNG,
                    removeBackground: removeBackground
                )
                let cellMax = CGFloat(max(extracted.cgImage.width, extracted.cgImage.height))
                if cellMax > fallbackMaxSide {
                    fallbackMaxSide = cellMax
                }
                if (!removeBackground || extracted.backgroundRemoved) && cellMax > cleanMaxSide {
                    cleanMaxSide = cellMax
                }
                extractedCells.append((pose: pose, image: extracted.cgImage, backgroundRemoved: extracted.backgroundRemoved))
            }
        }

        let sheetMaxSide = cleanMaxSide > 0 ? cleanMaxSide : fallbackMaxSide
        guard !extractedCells.isEmpty, sheetMaxSide > 0 else {
            throw SpriteSheetError.slicingFailed
        }

        // Normalize all poses with ONE shared scale factor so narrower passing/sitting poses
        // never get blown up larger than wider extended walk strides. If background removal
        // failed on a single cell, cap that cell independently so it doesn't shrink the rest.
        let sharedScale = min(1.0, processor.maxDimension / sheetMaxSide)
        var results: [PetPose: Data] = [:]
        for item in extractedCells {
            let cellMax = CGFloat(max(item.image.width, item.image.height))
            let scale = (removeBackground && !item.backgroundRemoved && cellMax > sheetMaxSide)
                ? min(1.0, processor.maxDimension / cellMax)
                : sharedScale
            results[item.pose] = try processor.scaleAndEncodePNG(item.image, scale: scale)
        }

        guard let idleData = results[.idle] ?? results.values.first else {
            throw SpriteSheetError.slicingFailed
        }

        return SlicedSpriteSheet(poses: results, idlePNGData: idleData)
    }

    private func decodeFullImage(from source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return oriented
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func encodePNG(_ cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}
