import Foundation

public struct Enumeration: Sendable {
    public let sdefName: String
    public let cases: [(name: String, code: Code)]

    public func code(named name: String) -> Code {
        guard let found = cases.first(where: { $0.name == name })?.code else {
            preconditionFailure("the enumeration '\(sdefName)' has no case '\(name)'")
        }
        return found
    }

    public func name(for code: Code) -> String? {
        cases.first { $0.code == code }?.name
    }
}

public enum Kind: Sendable, Equatable {
    case text
    case integer
    case number
    case boolean
    case date
    case rectangle
    case reference(String)
    case choice(String)
}

public struct PropertyDefinition: Sendable {
    public let name: String
    public let code: Code
    public let kind: Kind
    public let writable: Bool

    init(_ name: String, _ code: Code, _ kind: Kind, writable: Bool = false) {
        self.name = name
        self.code = code
        self.kind = kind
        self.writable = writable
    }
}

public struct CommandTerm: Sendable {
    public let name: String
    public let eventClass: Code
    public let eventID: Code
    public let parameters: [String: Code]

    init(_ name: String, _ eventClass: Code, _ eventID: Code, parameters: [String: Code] = [:]) {
        self.name = name
        self.eventClass = eventClass
        self.eventID = eventID
        self.parameters = parameters
    }

    public func parameter(_ parameterName: String) -> Code {
        guard let code = parameters[parameterName] else {
            preconditionFailure("the command '\(name)' has no parameter '\(parameterName)'")
        }
        return code
    }

    public func event(
        direct: EventValue? = nil, _ fields: [(String, EventValue)] = [], subject: Specifier? = nil
    ) -> ScriptEvent {
        ScriptEvent(
            eventClass, eventID, direct: direct, fields.map { RecordField(parameter($0.0), $0.1) },
            subject: subject)
    }
}

public enum SafariTerms {

    static let application = Code("capp")
    static let window = Code("cwin")
    static let document = Code("docu")
    static let tab = Code("bTab")

    static let classes: [(name: String, code: Code)] = [
        ("application", application), ("window", window), ("document", document), ("tab", tab),
    ]

    static let standardSuite = Code("core")
    static let safariSuite = Code("sfri")
    static let printSuite = Code("aevt")
    static let endOfContainer = Code("end ")

    enum Properties {
        static let applicationName = PropertyDefinition("name", "pnam", .text)
        static let frontmost = PropertyDefinition("frontmost", "pisf", .boolean)
        static let version = PropertyDefinition("version", "vers", .text)

        static let windowName = PropertyDefinition("name", "pnam", .text)
        static let windowID = PropertyDefinition("id", "ID  ", .integer)
        static let windowIndex = PropertyDefinition("index", "pidx", .integer, writable: true)
        static let bounds = PropertyDefinition("bounds", "pbnd", .rectangle, writable: true)
        static let closeable = PropertyDefinition("closeable", "hclb", .boolean)
        static let miniaturizable = PropertyDefinition("miniaturizable", "ismn", .boolean)
        static let miniaturized = PropertyDefinition("miniaturized", "pmnd", .boolean, writable: true)
        static let resizable = PropertyDefinition("resizable", "prsz", .boolean)
        static let windowVisible = PropertyDefinition("visible", "pvis", .boolean, writable: true)
        static let zoomable = PropertyDefinition("zoomable", "iszm", .boolean)
        static let zoomed = PropertyDefinition("zoomed", "pzum", .boolean, writable: true)
        static let windowDocument = PropertyDefinition("document", "docu", .reference("document"))
        static let currentTab = PropertyDefinition("current tab", "cTab", .reference("tab"), writable: true)

        static let tabName = PropertyDefinition("name", "pnam", .text)
        static let tabURL = PropertyDefinition("URL", "pURL", .text, writable: true)
        static let tabIndex = PropertyDefinition("index", "pidx", .number)
        static let tabText = PropertyDefinition("text", "ctxt", .text)
        static let tabSource = PropertyDefinition("source", "conT", .text)
        static let tabVisible = PropertyDefinition("visible", "pvis", .boolean)

        static let documentName = PropertyDefinition("name", "pnam", .text)
        static let documentModified = PropertyDefinition("modified", "imod", .boolean)
        static let documentURL = PropertyDefinition("URL", "pURL", .text, writable: true)

        static let printCopies = PropertyDefinition("copies", "lwcp", .integer, writable: true)
        static let printCollating = PropertyDefinition("collating", "lwcl", .boolean, writable: true)
        static let printStartingPage = PropertyDefinition("starting page", "lwfp", .integer, writable: true)
        static let printEndingPage = PropertyDefinition("ending page", "lwlp", .integer, writable: true)
        static let printPagesAcross = PropertyDefinition("pages across", "lwla", .integer, writable: true)
        static let printPagesDown = PropertyDefinition("pages down", "lwld", .integer, writable: true)
        static let printTime = PropertyDefinition("requested print time", "lwqt", .date, writable: true)
        static let printErrorHandling = PropertyDefinition(
            "error handling", "lweh", .choice("printing error handling"), writable: true)
        static let printFaxNumber = PropertyDefinition("fax number", "faxn", .text, writable: true)
        static let printTargetPrinter = PropertyDefinition("target printer", "trpr", .text, writable: true)
    }

    static let propertyTerms: [(owner: String, definitions: [PropertyDefinition])] = [
        ("application", [Properties.applicationName, Properties.frontmost, Properties.version]),
        (
            "window",
            [
                Properties.windowName, Properties.windowID, Properties.windowIndex, Properties.bounds,
                Properties.closeable, Properties.miniaturizable, Properties.miniaturized,
                Properties.resizable, Properties.windowVisible, Properties.zoomable, Properties.zoomed,
                Properties.windowDocument, Properties.currentTab,
            ]
        ),
        (
            "tab",
            [
                Properties.tabName, Properties.tabURL, Properties.tabIndex, Properties.tabText,
                Properties.tabSource, Properties.tabVisible,
            ]
        ),
        ("document", [Properties.documentName, Properties.documentModified, Properties.documentURL]),
    ]

    static let printSettingsTerms: [PropertyDefinition] = [
        Properties.printCopies, Properties.printCollating, Properties.printStartingPage,
        Properties.printEndingPage, Properties.printPagesAcross, Properties.printPagesDown,
        Properties.printTime, Properties.printErrorHandling, Properties.printFaxNumber,
        Properties.printTargetPrinter,
    ]

    static let elementTerms: [(owner: String, element: String)] = [
        ("application", "window"), ("application", "document"), ("window", "tab"),
    ]

    static let saveOptions = Enumeration(
        sdefName: "save options", cases: [("yes", "yes "), ("no", "no  "), ("ask", "ask ")])
    static let printingErrorHandling = Enumeration(
        sdefName: "printing error handling", cases: [("standard", "lwst"), ("detailed", "lwdt")])

    static let enumerations = [saveOptions, printingErrorHandling]

    enum Commands {
        static let get = CommandTerm("get", standardSuite, "getd")
        static let set = CommandTerm("set", standardSuite, "setd", parameters: ["to": "data"])
        static let count = CommandTerm("count", standardSuite, "cnte", parameters: ["each": "kocl"])
        static let make = CommandTerm(
            "make", standardSuite, "crel", parameters: ["new": "kocl", "at": "insh", "with properties": "prdt"])
        static let close = CommandTerm(
            "close", standardSuite, "clos", parameters: ["saving": "savo", "saving in": "kfil"])
        static let print = CommandTerm(
            "print", printSuite, "pdoc", parameters: ["with properties": "prdt", "print dialog": "pdlg"])
        static let doJavaScript = CommandTerm("do JavaScript", safariSuite, "dojs", parameters: ["in": "dcnm"])
        static let emailContents = CommandTerm("email contents", safariSuite, "mlct", parameters: ["of": "dcnm"])
        static let searchTheWeb = CommandTerm(
            "search the web", safariSuite, "srch", parameters: ["in": "dcnm", "for": "qury"])
        static let showBookmarks = CommandTerm("show bookmarks", safariSuite, "opbk")
        static let addReadingListItem = CommandTerm(
            "add reading list item", safariSuite, "arli",
            parameters: ["and preview text": "rlip", "with title": "rlit"])

        static let all = [
            get, set, count, make, close, print, doJavaScript, emailContents, searchTheWeb, showBookmarks,
            addReadingListItem,
        ]
    }

    static func window(_ identifier: Int) -> Specifier {
        Specifier.application.identified(window, identifier)
    }

    static func tab(_ index: Int, inWindow identifier: Int) -> Specifier {
        window(identifier).element(tab, index)
    }

    static func tabs(inWindow identifier: Int) -> Specifier {
        window(identifier).every(tab)
    }

    static func windowDocument(_ identifier: Int) -> Specifier {
        window(identifier).property(Properties.windowDocument.code)
    }
}
