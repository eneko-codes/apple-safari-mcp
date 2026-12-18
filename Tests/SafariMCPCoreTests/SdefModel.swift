import AppKit
import Foundation

struct SdefProperty {
    let name: String
    let code: String
    let types: [String]
    let readOnly: Bool
}

struct SdefClass {
    let name: String
    let code: String
    var properties: [SdefProperty] = []
    var elements: [String] = []
}

struct SdefCommand {
    let name: String
    let code: String
    var parameters: [String: String] = [:]
}

struct SdefEnumeration {
    let name: String
    let code: String
    var cases: [String: String] = [:]
}

struct SdefModel {
    var classes: [String: SdefClass] = [:]
    var commands: [String: SdefCommand] = [:]
    var enumerations: [String: SdefEnumeration] = [:]
    var records: [String: SdefClass] = [:]

    static let bundleIdentifier = "com.apple.Safari"
    static let relativePath = "Contents/Resources/Safari.sdef"

    static func locate() -> URL? {
        var applications: [URL] = []
        if let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            applications.append(installed)
        }
        applications.append(URL(fileURLWithPath: "/Applications/Safari.app"))
        applications.append(URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"))
        return applications.map { $0.appendingPathComponent(relativePath) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func load(_ url: URL) throws -> SdefModel {
        var model = SdefModel()
        let document = try XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement() else { throw CocoaError(.fileReadCorruptFile) }
        for include in root.elements(forName: "xi:include") {
            guard let reference = include.attribute(forName: "href")?.stringValue, let target = URL(string: reference)
            else { continue }
            let standard = try XMLDocument(contentsOf: target, options: [.nodeLoadExternalEntitiesNever])
            model.add(dictionary: standard.rootElement())
        }
        model.add(dictionary: root)
        return model
    }

    private mutating func add(dictionary root: XMLElement?) {
        for suite in root?.elements(forName: "suite") ?? [] {
            for element in suite.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                switch element.name {
                case "class": add(classElement: element, name: element.attribute(forName: "name")?.stringValue)
                case "class-extension": add(classElement: element, name: element.attribute(forName: "extends")?.stringValue)
                case "record-type": add(recordElement: element)
                case "command": add(commandElement: element)
                case "enumeration": add(enumerationElement: element)
                default: break
                }
            }
        }
    }

    private static func found(from element: XMLElement, name: String) -> SdefClass {
        var found = SdefClass(name: name, code: element.attribute(forName: "code")?.stringValue ?? "")
        for child in element.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            switch child.name {
            case "element":
                if let type = child.attribute(forName: "type")?.stringValue { found.elements.append(type) }
            case "property":
                var types = child.attribute(forName: "type")?.stringValue.map { [$0] } ?? []
                for type in child.elements(forName: "type") {
                    if let value = type.attribute(forName: "type")?.stringValue { types.append(value) }
                }
                found.properties.append(
                    SdefProperty(
                        name: child.attribute(forName: "name")?.stringValue ?? "",
                        code: child.attribute(forName: "code")?.stringValue ?? "", types: types,
                        readOnly: child.attribute(forName: "access")?.stringValue == "r"))
            default: break
            }
        }
        return found
    }

    private mutating func add(classElement element: XMLElement, name: String?) {
        guard let name else { return }
        var added = Self.found(from: element, name: name)
        if let existing = classes[name] {
            added = SdefClass(
                name: name, code: existing.code.isEmpty ? added.code : existing.code,
                properties: existing.properties + added.properties, elements: existing.elements + added.elements)
        }
        classes[name] = added
    }

    private mutating func add(recordElement element: XMLElement) {
        guard let name = element.attribute(forName: "name")?.stringValue else { return }
        records[name] = Self.found(from: element, name: name)
    }

    private mutating func add(commandElement element: XMLElement) {
        guard let name = element.attribute(forName: "name")?.stringValue else { return }
        var found = SdefCommand(name: name, code: element.attribute(forName: "code")?.stringValue ?? "")
        for parameter in element.elements(forName: "parameter") {
            guard let parameterName = parameter.attribute(forName: "name")?.stringValue else { continue }
            found.parameters[parameterName] = parameter.attribute(forName: "code")?.stringValue ?? ""
        }
        commands[name] = found
    }

    private mutating func add(enumerationElement element: XMLElement) {
        guard let name = element.attribute(forName: "name")?.stringValue else { return }
        var found = SdefEnumeration(name: name, code: element.attribute(forName: "code")?.stringValue ?? "")
        for enumerator in element.elements(forName: "enumerator") {
            guard let caseName = enumerator.attribute(forName: "name")?.stringValue else { continue }
            found.cases[caseName] = enumerator.attribute(forName: "code")?.stringValue ?? ""
        }
        enumerations[name] = found
    }
}
