import AppKit
import PDFKit

// A PDF's own links whose spot PDFKit loses. A link may go to a "FitH" place ("page 36, with height 614.6 at the top of
// the window"), often through a named place ("ref-liederiv"); David Tong's lecture notes do this for every link.
// PDFKit reads only the page and reports the spot as unspecified, so a click, and the link preview, land at the top of
// the page. Lookup reads the spot from the file itself (`raw` below) and puts it on the link, in memory only (the file
// is never changed), for the links on the pages in view: `ReferenceLinks.viewMoved` calls `fill` whenever a page view
// moves, and each page is looked at once. "XYZ" places (most PDFs, arXiv papers) PDFKit reads itself.

enum LinkSpots {
    /// What a link's place in the file says, besides its page: the left edge and the height at the top of the window,
    /// each nil when the place doesn't give it.
    struct Spot: Equatable, Sendable {
        var left: CGFloat?
        var top: CGFloat?
    }

    /// What has been done for a document: the pages already looked at, and its named places once read.
    private final class State {
        var examined = Set<Int>()
        var names: [String: Spot]?
    }

    private nonisolated(unsafe) static let stateKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))

    private static func state(of document: PDFDocument) -> State {
        if let state = objc_getAssociatedObject(document, stateKey) as? State { return state }
        let made = State()
        objc_setAssociatedObject(document, stateKey, made, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return made
    }

    /// The pages in `view` (and one either side) get their links' spots, each page once.
    @MainActor
    static func fill(pagesIn view: PDFView) {
        guard let document = view.document, let range = view.pagesInView else { return }
        let state = state(of: document)
        for index in max(0, range.lowerBound - 1)...min(document.pageCount - 1, range.upperBound + 1)
        where !state.examined.contains(index) {
            state.examined.insert(index)
            if let page = document.page(at: index) { _ = fill(page, in: document, state: state) }
        }
    }

    /// Gives each link on `page` whose place has no spot the spot its place in the file gives. How many it gave.
    @discardableResult
    @MainActor
    static func fill(_ page: PDFPage, in document: PDFDocument) -> Int {
        fill(page, in: document, state: state(of: document))
    }

    @MainActor
    private static func fill(_ page: PDFPage, in document: PDFDocument, state: State) -> Int {
        let unspecified = kPDFDestinationUnspecifiedValue
        let lost = page.annotations.filter { annotation in
            guard annotation.type == "Link" else { return false }
            let destination = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination
            return destination?.page != nil && destination?.point.y == unspecified
        }
        guard !lost.isEmpty, let pageRef = page.pageRef else { return 0 }
        let inFile = raw(pageRef)
        guard !inFile.isEmpty else { return 0 }
        var filled = 0
        for annotation in lost {
            let bounds = annotation.bounds
            guard let entry = inFile.first(where: { close($0.rect, bounds) }) else { continue }
            let spot: Spot?
            switch entry.place {
            case .spot(let given): spot = given
            case .name(let name):
                if state.names == nil, let pdf = document.documentRef { state.names = namedPlaces(pdf) }
                spot = state.names?[name]
            }
            guard let spot, let top = spot.top,
                  let destination = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination,
                  let target = destination.page else { continue }
            let point = CGPoint(x: spot.left ?? target.bounds(for: .cropBox).minX, y: top)
            let fixed = PDFDestination(page: target, at: point)
            if annotation.destination != nil { annotation.destination = fixed } else { annotation.action = PDFActionGoTo(destination: fixed) }
            filled += 1
        }
        return filled
    }

    /// Whether two rects are the same link's (the file's numbers and PDFKit's differ by rounding).
    static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.6 && abs(a.minY - b.minY) < 0.6 && abs(a.maxX - b.maxX) < 0.6 && abs(a.maxY - b.maxY) < 0.6
    }

    // MARK: Reading the file

    enum Place: Equatable, Sendable {
        case spot(Spot)
        case name(String)
    }

    /// Every link on a page as the file has it: its rect and its place (a spot, or a name to look up).
    static func raw(_ page: CGPDFPage) -> [(rect: CGRect, place: Place)] {
        guard let dictionary = page.dictionary else { return [] }
        var annotations: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annotations), let annotations else { return [] }
        var found: [(CGRect, Place)] = []
        for index in 0..<CGPDFArrayGetCount(annotations) {
            var annotation: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotations, index, &annotation), let annotation,
                  name(in: annotation, "Subtype") == "Link", let rect = rect(in: annotation) else { continue }
            var place: CGPDFObjectRef?
            if !CGPDFDictionaryGetObject(annotation, "Dest", &place) {
                var action: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(annotation, "A", &action), let action, name(in: action, "S") == "GoTo",
                      CGPDFDictionaryGetObject(action, "D", &place) else { continue }
            }
            if let place, let read = self.place(place) { found.append((rect, read)) }
        }
        return found
    }

    /// A place: an array ([page /FitH top] …) gives a spot; a name or string is looked up later.
    private static func place(_ object: CGPDFObjectRef) -> Place? {
        switch CGPDFObjectGetType(object) {
        case .array:
            var array: CGPDFArrayRef?
            guard CGPDFObjectGetValue(object, .array, &array), let array else { return nil }
            return spot(array).map(Place.spot)
        case .name:
            var name: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(object, .name, &name), let name else { return nil }
            return .name(String(cString: name))
        case .string:
            var string: CGPDFStringRef?
            guard CGPDFObjectGetValue(object, .string, &string), let string,
                  let text = CGPDFStringCopyTextString(string) as String? else { return nil }
            return .name(text)
        default:
            return nil
        }
    }

    /// The spot an explicit place gives: [page /XYZ left top zoom], [page /FitH top], [page /FitBH top],
    /// [page /FitR left bottom right top], [page /FitV left] (no top), [page /Fit] (nothing).
    static func spot(_ array: CGPDFArrayRef) -> Spot? {
        var kind: UnsafePointer<CChar>?
        guard CGPDFArrayGetCount(array) >= 2, CGPDFArrayGetName(array, 1, &kind), let kind else { return nil }
        func number(_ index: Int) -> CGFloat? {
            guard index < CGPDFArrayGetCount(array) else { return nil }
            var value: CGPDFReal = 0
            return CGPDFArrayGetNumber(array, index, &value) ? value : nil   // null: not given
        }
        switch String(cString: kind) {
        case "XYZ": return Spot(left: number(2), top: number(3))
        case "FitH", "FitBH": return Spot(left: nil, top: number(2))
        case "FitR": return Spot(left: number(2), top: number(5))
        case "FitV", "FitBV": return Spot(left: number(2), top: nil)
        default: return Spot(left: nil, top: nil)
        }
    }

    /// Every named place in the file with the spot it gives: the catalog's /Dests, and its /Names /Dests tree.
    static func namedPlaces(_ pdf: CGPDFDocument) -> [String: Spot] {
        guard let catalog = pdf.catalog else { return [:] }
        var places: [String: Spot] = [:]
        func add(_ key: String, _ value: CGPDFObjectRef) {
            var array: CGPDFArrayRef?
            if CGPDFObjectGetValue(value, .array, &array), let array {
                if let spot = spot(array) { places[key] = spot }
                return
            }
            var dictionary: CGPDFDictionaryRef?   // << /D [page /FitH top] >>
            if CGPDFObjectGetValue(value, .dictionary, &dictionary), let dictionary,
               CGPDFDictionaryGetArray(dictionary, "D", &array), let array, let spot = spot(array) {
                places[key] = spot
            }
        }
        var dests: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Dests", &dests), let dests {
            CGPDFDictionaryApplyBlock(dests, { key, value, _ in
                add(String(cString: key), value)
                return true
            }, nil)
        }
        var names: CGPDFDictionaryRef?, tree: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
           CGPDFDictionaryGetDictionary(names, "Dests", &tree), let tree {
            var depth = 0
            func walk(_ node: CGPDFDictionaryRef) {
                depth += 1
                defer { depth -= 1 }
                guard depth < 32 else { return }   // a tree that loops back on itself
                var pairs: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(node, "Names", &pairs), let pairs {
                    var index = 0
                    while index + 1 < CGPDFArrayGetCount(pairs) {
                        var key: CGPDFStringRef?, value: CGPDFObjectRef?
                        if CGPDFArrayGetString(pairs, index, &key), let key, let text = CGPDFStringCopyTextString(key) as String?,
                           CGPDFArrayGetObject(pairs, index + 1, &value), let value {
                            add(text, value)
                        }
                        index += 2
                    }
                }
                var kids: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
                    for index in 0..<CGPDFArrayGetCount(kids) {
                        var kid: CGPDFDictionaryRef?
                        if CGPDFArrayGetDictionary(kids, index, &kid), let kid { walk(kid) }
                    }
                }
            }
            walk(tree)
        }
        return places
    }

    private static func name(in dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var name: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &name), let name else { return nil }
        return String(cString: name)
    }

    private static func rect(in dictionary: CGPDFDictionaryRef) -> CGRect? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Rect", &array), let array, CGPDFArrayGetCount(array) == 4 else { return nil }
        var values: [CGFloat] = []
        for index in 0..<4 {
            var value: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, index, &value) else { return nil }
            values.append(value)
        }
        return CGRect(x: min(values[0], values[2]), y: min(values[1], values[3]),
                      width: abs(values[2] - values[0]), height: abs(values[3] - values[1]))
    }
}
