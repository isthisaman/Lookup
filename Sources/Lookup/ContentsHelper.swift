import Foundation

// Reading a book for a table of contents in a helper process: Lookup's own executable started with
// `--contents-helper <job JSON>` reads the book (ContentsReading) and exits. PDFKit stops the whole program that asks
// where text sits on some pages (Shankar's QFT and Condensed Matter, p. 310: CoreGraphics traps in
// `Selection::cacheRectsAndTransforms` for any selection there, its text alone is fine), and no page tells beforehand
// (428 of that book's pages carry the same odd font). So the reading never happens in Lookup's own process: the helper
// says `page <n>` before asking PDFKit about each page and `result <JSON>` (or `none`) at the end; when it dies, it's
// started again without the page it was on, up to `restarts` times. Its memory (~60 MB for a big book) never counts
// against Lookup either.

enum ContentsHelper {
    struct Job: Codable, Sendable {
        var path: String
        var firstPage: Int?
        var skipping: [Int]
        /// Checks only: the helper stops itself when it comes to this page, as PDFKit does on some pages.
        var stopsAt: Int?
    }

    /// What a reading in the helper came to.
    enum Outcome: Sendable {
        /// The book's table of contents (nil: no printed Contents page found), and the pages PDFKit stopped on.
        case read(ContentsReading.Result?, skipped: [Int])
        /// The helper couldn't read it: it didn't start, kept stopping, or took longer than `timeLimit`.
        case failed
    }

    nonisolated static let flag = "--contents-helper"
    /// How many times the helper is started again after stopping on a page.
    nonisolated static let restarts = 5
    /// How long one reading may take (Arfken, 1,200 pages: ~10 s).
    nonisolated static let timeLimit: TimeInterval = 180

    /// Checks: the page a helper should stop itself at (see `Job.stopsAt`); set before making, read when it starts.
    nonisolated(unsafe) static var stopsAtForChecks: Int?

    /// Call first thing in `main`: if this process is a contents helper, it reads and exits here.
    nonisolated static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: flag), at + 1 < arguments.count else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let data = arguments[at + 1].data(using: .utf8), let job = try? JSONDecoder().decode(Job.self, from: data) else {
            print("error the job couldn't be read")
            exit(2)
        }
        let result = ContentsReading.read(URL(fileURLWithPath: job.path), firstPage: job.firstPage, skipping: Set(job.skipping),
                                          looking: { page in
            print("page \(page)")
            if page == job.stopsAt { abort() }
        })
        if let result, let json = try? JSONEncoder().encode(result), let line = String(data: json, encoding: .utf8) {
            print("result " + line)
        } else {
            print("none")
        }
        exit(0)
    }

    /// Reads the book at `url` in a helper (`executable`, Lookup's own), started again without the page it stopped on.
    /// Blocks until it's done: call it off the main thread.
    nonisolated static func read(_ url: URL, firstPage: Int?, executable: URL? = Bundle.main.executableURL) -> Outcome {
        guard let executable else { return .failed }
        var skipping: [Int] = []
        let stopsAt = stopsAtForChecks
        for _ in 0...restarts {
            let job = Job(path: url.path, firstPage: firstPage, skipping: skipping, stopsAt: stopsAt)
            switch run(job, executable: executable) {
            case .result(let result):
                return .read(result, skipped: skipping)
            case .stopped(let page?) where !skipping.contains(page):
                skipping.append(page)
            case .stopped:
                return .failed
            }
        }
        return .failed
    }

    enum Run {
        case result(ContentsReading.Result?)
        /// It ended without a result: the page it was on, if any.
        case stopped(atPage: Int?)
    }

    private static func run(_ job: Job, executable: URL) -> Run {
        guard let json = try? JSONEncoder().encode(job), let argument = String(data: json, encoding: .utf8) else {
            return .stopped(atPage: nil)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = [flag, argument]
        process.qualityOfService = .userInitiated
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .stopped(atPage: nil) }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit, execute: timer)
        let output = pipe.fileHandleForReading.readDataToEndOfFile()   // ends when the helper does
        process.waitUntilExit()
        timer.cancel()
        return parse(String(decoding: output, as: UTF8.self))
    }

    /// The helper's output read: its result, or the last page it was on.
    static func parse(_ output: String) -> Run {
        var page: Int?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("result "), let data = line.dropFirst("result ".count).data(using: .utf8),
               let result = try? JSONDecoder().decode(ContentsReading.Result.self, from: data) {
                return .result(result)
            }
            if line == "none" { return .result(nil) }
            if line.hasPrefix("page "), let number = Int(line.dropFirst("page ".count)) { page = number }
        }
        return .stopped(atPage: page)
    }
}
