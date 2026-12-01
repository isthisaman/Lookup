import AppKit
import CryptoKit

// For a formula SwiftMath can't read: an installed TeX typesets it (pdflatex, in the background), once per formula;
// the one-formula PDF and its measurements are kept in Caches/<bundle id>/latex, so it's instant from then on, across
// launches. Found in the usual places (MacTeX / BasicTeX in /Library/TeX/texbin, TinyTeX in ~/Library/TinyTeX,
// Homebrew), or where Settings ▸ Math points. No packages are needed beyond what any TeX has (amsmath, amssymb), plus
// the owner's own (Settings), and pdflatex runs with shell commands off.

@MainActor
final class TeXFallback {
    static let shared = TeXFallback()

    /// pdflatex, if one was found (looked for once; again whenever the chosen one changes, Restore Defaults included).
    var pdflatex: URL? {
        let chosen = Preferences.texPath
        if !looked || chosen != lookedFor {
            looked = true
            lookedFor = chosen
            found = Self.find(chosen: chosen, home: NSHomeDirectory(),
                              exists: { FileManager.default.isExecutableFile(atPath: $0) }).map(URL.init(fileURLWithPath:))
        }
        return found
    }
    private var looked = false
    private var lookedFor: String?
    private var found: URL?

    /// Look again (the chosen path changed).
    func lookAgain() { looked = false }

    /// Where pdflatex usually is, in order.
    nonisolated static func candidates(home: String) -> [String] {
        ["/Library/TeX/texbin/pdflatex",
         home + "/Library/TinyTeX/bin/universal-darwin/pdflatex",
         home + "/Library/TinyTeX/bin/x86_64-darwin/pdflatex",
         home + "/Library/TinyTeX/bin/aarch64-darwin/pdflatex",
         "/opt/homebrew/bin/pdflatex",
         "/usr/local/bin/pdflatex"]
    }

    /// The pdflatex to use: the chosen one (nil if it's gone); with none chosen, the first of the usual places that
    /// has one.
    nonisolated static func find(chosen: String?, home: String, exists: (String) -> Bool) -> String? {
        if let chosen, !chosen.isEmpty {
            let path = (chosen as NSString).expandingTildeInPath
            return exists(path) ? path : nil
        }
        return candidates(home: home).first(where: exists)
    }

    /// What Settings says about it: where it was found, or that none was.
    var status: String {
        guard let pdflatex else { return "No TeX found. Install BasicTeX, MacTeX or TinyTeX to use this." }
        let path = pdflatex.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return "Using \(path)"
    }

    // MARK: Typesetting

    let cacheDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader").appendingPathComponent("latex")
    }()

    private let queue = DispatchQueue(label: "local.lookup.tex", qos: .userInitiated)
    /// Formulas being typeset now (by key), so each is asked for once.
    private var pending: Set<String> = []
    /// Formulas TeX couldn't do, this launch (by key): not tried again until Lookup is next opened or the TeX
    /// settings change, so installing a missing package and reopening Lookup lets them through.
    private var failed: Set<String> = []
    /// Bumped by `forget`: a run started before it doesn't record its failure under the new settings.
    private var generation = 0
    private let pictures: NSCache<NSString, MathRenderer.Picture> = {
        let cache = NSCache<NSString, MathRenderer.Picture>()
        cache.countLimit = 200
        return cache
    }()

    /// How many formulas were handed to pdflatex (checks).
    private(set) var requestCount = 0

    /// The formula typeset by TeX, at `size` points in `color`, if it's ready; otherwise nil, and (once) it's handed to
    /// pdflatex in the background, after which `MathText.didChange` is posted. Nil too if TeX couldn't typeset it.
    func picture(_ latex: String, size: CGFloat, color: NSColor, display: Bool) -> MathRenderer.Picture? {
        guard let pdflatex else { return nil }
        let packages = Self.packages(Preferences.texPackages)
        let key = Self.key(latex, display: display, packages: packages)
        let pdf = cacheDirectory.appendingPathComponent(key + ".pdf")
        let metrics = cacheDirectory.appendingPathComponent(key + ".json")
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let drawn = "\(key)|\(size)|\(srgb.redComponent),\(srgb.greenComponent),\(srgb.blueComponent)|\(MathRenderer.scale)" as NSString
        if let known = pictures.object(forKey: drawn) { return known }
        if FileManager.default.fileExists(atPath: pdf.path),
           let data = try? Data(contentsOf: metrics), let measured = try? JSONDecoder().decode(Measured.self, from: data) {
            guard let picture = Self.draw(pdf: pdf, measured: measured, size: size, color: srgb, scale: MathRenderer.scale) else { return nil }
            pictures.setObject(picture, forKey: drawn)
            return picture
        }
        guard !failed.contains(key), !pending.contains(key) else { return nil }
        pending.insert(key)
        requestCount += 1
        let directory = cacheDirectory, generation = generation
        queue.async {
            let ok = Self.typeset(latex, display: display, packages: packages, with: pdflatex, into: directory, key: key)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let fallback = TeXFallback.shared
                    fallback.pending.remove(key)
                    if !ok, fallback.generation == generation { fallback.failed.insert(key) }
                    NotificationCenter.default.post(name: MathText.didChange, object: nil)
                }
            }
        }
        return nil
    }

    /// Forgets the typeset formulas (Settings: the packages changed, or a different TeX).
    func forget() {
        pictures.removeAllObjects()
        failed.removeAll()
        generation += 1
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    /// A formula's box as TeX measured it, in TeX points.
    struct Measured: Codable {
        var width: Double
        var height: Double
        var depth: Double
    }

    /// The owner's extra packages as `\usepackage` names: letters, digits, hyphens; commas or spaces between.
    nonisolated static func packages(_ setting: String) -> [String] {
        setting.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
            .filter { name in !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }

    nonisolated static func key(_ latex: String, display: Bool, packages: [String]) -> String {
        let digest = SHA256.hash(data: Data("v1|\(display)|\(packages.joined(separator: ","))|\(latex)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The LaTeX file for one formula: it measures the formula's box (written to the log), makes the page exactly that
    /// size plus a point all round, and ships out only the formula. No packages beyond amsmath / amssymb and `packages`.
    nonisolated static func document(_ latex: String, display: Bool, packages: [String]) -> String {
        let extra = packages.isEmpty ? "" : "\\usepackage{\(packages.joined(separator: ","))}\n"
        return """
        \\documentclass{article}
        \\usepackage{amsmath,amssymb}
        \(extra)\\pagestyle{empty}
        \\begin{document}
        \\setbox0=\\hbox{$\(display ? "\\displaystyle " : "")\(latex)$}
        \\immediate\\write16{LOOKUPBOX:\\the\\wd0:\\the\\ht0:\\the\\dp0}
        \\pdfpagewidth=\\wd0 \\advance\\pdfpagewidth by 2pt
        \\pdfpageheight=\\ht0 \\advance\\pdfpageheight by \\dp0 \\advance\\pdfpageheight by 2pt
        \\hoffset=-1in \\voffset=-1in
        \\shipout\\vbox{\\kern1pt\\hbox{\\kern1pt\\box0}}
        \\end{document}

        """
    }

    /// The box measurements from pdflatex's output (`LOOKUPBOX:12.3pt:4.5pt:1.2pt`).
    nonisolated static func measured(fromLog log: String) -> Measured? {
        guard let line = log.components(separatedBy: .newlines).first(where: { $0.hasPrefix("LOOKUPBOX:") }) else { return nil }
        let parts = line.dropFirst("LOOKUPBOX:".count).split(separator: ":").map { Double($0.replacingOccurrences(of: "pt", with: "")) }
        guard parts.count == 3, let width = parts[0], let height = parts[1], let depth = parts[2] else { return nil }
        return Measured(width: width, height: height, depth: depth)
    }

    /// Runs pdflatex on the formula in a folder of its own (10 s at most); keeps the PDF and its measurements under
    /// `key` in `directory`. False if it failed.
    nonisolated static func typeset(_ latex: String, display: Bool, packages: [String], with pdflatex: URL,
                                    into directory: URL, key: String) -> Bool {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("lookup-tex-" + UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try document(latex, display: display, packages: packages).write(to: work.appendingPathComponent("formula.tex"),
                                                                             atomically: true, encoding: .utf8)
        } catch { return false }
        let process = Process()
        process.executableURL = pdflatex
        process.arguments = ["-interaction=nonstopmode", "-halt-on-error", "-no-shell-escape", "formula.tex"]
        process.currentDirectoryURL = work
        // Its output goes to a file, read once it's done: reading a pipe to its end would wait for pdflatex however
        // long it ran, and the time limit would never apply.
        let outputURL = work.appendingPathComponent("output.txt")
        guard fm.createFile(atPath: outputURL.path, contents: nil),
              let output = try? FileHandle(forWritingTo: outputURL) else { return false }
        defer { try? output.close() }
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }
        if done.wait(timeout: .now() + 10) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
            return false
        }
        let log = (try? Data(contentsOf: outputURL)) ?? Data()
        guard process.terminationStatus == 0, let measured = measured(fromLog: String(decoding: log, as: UTF8.self)),
              let json = try? JSONEncoder().encode(measured) else { return false }
        do {
            let pdf = directory.appendingPathComponent(key + ".pdf")
            try? fm.removeItem(at: pdf)
            try fm.moveItem(at: work.appendingPathComponent("formula.pdf"), to: pdf)
            try json.write(to: directory.appendingPathComponent(key + ".json"))
        } catch { return false }
        return true
    }

    /// The PDF drawn at `size` points (TeX set it at 10pt) in `color`, its baseline from the measurements.
    nonisolated static func draw(pdf: URL, measured: Measured, size: CGFloat, color: NSColor, scale: CGFloat) -> MathRenderer.Picture? {
        guard let document = CGPDFDocument(pdf as CFURL), let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        let factor = size / 10
        let width = box.width * factor, height = box.height * factor
        let pixelsWide = Int(ceil(width * scale)), pixelsHigh = Int(ceil(height * scale))
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide * pixelsHigh < 40_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: factor * scale, y: factor * scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        // The ink in the text's colour (the page itself is transparent).
        context.resetClip()
        context.concatenate(context.ctm.inverted())
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
        guard let image = context.makeImage() else { return nil }
        // The baseline: the depth below it, plus the point of page added below the box.
        let descent = CGFloat(measured.depth + 1) * factor
        return MathRenderer.Picture(image: NSImage(cgImage: image, size: NSSize(width: width, height: height)),
                                    ascent: height - descent, descent: descent)
    }
}
