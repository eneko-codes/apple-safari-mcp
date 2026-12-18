import CoreServices
import Foundation

enum Descriptors {

    static let objectDesiredClass = OSType(keyAEDesiredClass)
    static let objectContainer = OSType(keyAEContainer)
    static let objectForm = OSType(keyAEKeyForm)
    static let objectData = OSType(keyAEKeyData)
    static let formIndex = Code("indx")
    static let formName = Code("name")
    static let formIdentifier = Code("ID  ")
    static let formProperty = Code("prop")
    static let missingValue = Code("msng")
    static let allOrdinal = Code("all ")
    static let insertionPosition = Code("kpos")
    static let insertionObject = Code("kobj")
    static let subjectAttribute = Code("subj")

    static func descriptor(for value: EventValue) -> NSAppleEventDescriptor {
        switch value {
        case .missing:
            return NSAppleEventDescriptor(typeCode: missingValue.raw)
        case .boolean(let flag):
            return NSAppleEventDescriptor(boolean: flag)
        case .integer(let number):
            if let narrow = Int32(exactly: number) { return NSAppleEventDescriptor(int32: narrow) }
            var wide = Int64(number)
            return NSAppleEventDescriptor(descriptorType: DescType(typeSInt64), bytes: &wide, length: 8) ?? .null()
        case .real(let number):
            return NSAppleEventDescriptor(double: number)
        case .text(let text):
            return NSAppleEventDescriptor(string: text)
        case .date(let date):
            return NSAppleEventDescriptor(date: date)
        case .type(let code):
            return NSAppleEventDescriptor(typeCode: code.raw)
        case .enumerated(let code):
            return NSAppleEventDescriptor(enumCode: code.raw)
        case .list(let items):
            let list = NSAppleEventDescriptor.list()
            for (position, item) in items.enumerated() {
                list.insert(descriptor(for: item), at: position + 1)
            }
            return list
        case .record(let fields):
            let record = NSAppleEventDescriptor.record()
            for field in fields {
                record.setDescriptor(descriptor(for: field.value), forKeyword: field.key.raw)
            }
            return record
        case .specifier(let specifier):
            return descriptor(for: specifier)
        case .data(let code, let bytes):
            return NSAppleEventDescriptor(descriptorType: DescType(code.raw), data: bytes) ?? .null()
        case .insertion(let position, let specifier):
            let record = NSAppleEventDescriptor.record()
            record.setDescriptor(NSAppleEventDescriptor(enumCode: position.raw), forKeyword: insertionPosition.raw)
            record.setDescriptor(descriptor(for: specifier), forKeyword: insertionObject.raw)
            return record.coerce(toDescriptorType: DescType(typeInsertionLoc)) ?? record
        }
    }

    static func descriptor(for specifier: Specifier) -> NSAppleEventDescriptor {
        switch specifier {
        case .application:
            return NSAppleEventDescriptor.null()
        case .property(let code, let container):
            return objectSpecifier(
                want: Code(raw: UInt32(typeProperty)), container: container, form: formProperty,
                data: NSAppleEventDescriptor(typeCode: code.raw))
        case .element(let kind, let selector, let container):
            switch selector {
            case .index(let position):
                return objectSpecifier(
                    want: kind, container: container, form: formIndex,
                    data: NSAppleEventDescriptor(int32: Int32(position)))
            case .all:
                var ordinal = allOrdinal.raw
                let data = NSAppleEventDescriptor(
                    descriptorType: DescType(typeAbsoluteOrdinal), bytes: &ordinal,
                    length: MemoryLayout<UInt32>.size)
                return objectSpecifier(
                    want: kind, container: container, form: formIndex, data: data ?? .null())
            case .name(let name):
                return objectSpecifier(
                    want: kind, container: container, form: formName,
                    data: NSAppleEventDescriptor(string: name))
            case .identifier(let identifier):
                return objectSpecifier(
                    want: kind, container: container, form: formIdentifier, data: descriptor(for: identifier))
            }
        }
    }

    private static func objectSpecifier(
        want: Code, container: Specifier, form: Code, data: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: want.raw), forKeyword: objectDesiredClass)
        record.setDescriptor(descriptor(for: container), forKeyword: objectContainer)
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form.raw), forKeyword: objectForm)
        record.setDescriptor(data, forKeyword: objectData)
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    static func event(for event: ScriptEvent, target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let descriptor = NSAppleEventDescriptor(
            eventClass: event.eventClass.raw, eventID: event.eventID.raw, targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let direct = event.directObject {
            descriptor.setParam(Self.descriptor(for: direct), forKeyword: AEKeyword(keyDirectObject))
        }
        if let subject = event.subject {
            descriptor.setAttribute(Self.descriptor(for: subject), forKeyword: subjectAttribute.raw)
        }
        for parameter in event.parameters {
            descriptor.setParam(Self.descriptor(for: parameter.value), forKeyword: parameter.key.raw)
        }
        return descriptor
    }

    static func value(of descriptor: NSAppleEventDescriptor) -> EventValue {
        let unreadable = EventValue.data(Code(raw: descriptor.descriptorType), descriptor.data)
        switch descriptor.descriptorType {
        case DescType(typeNull):
            return .missing
        case DescType(typeBoolean), DescType(typeTrue), DescType(typeFalse):
            return .boolean(descriptor.booleanValue)
        case DescType(typeSInt16), DescType(typeSInt32):
            return .integer(Int(descriptor.int32Value))
        case DescType(typeUInt16), DescType(typeUInt32), DescType(typeSInt64), DescType(typeUInt64):
            return wide(descriptor).map(EventValue.integer) ?? unreadable
        case DescType(typeIEEE64BitFloatingPoint), DescType(typeIEEE32BitFloatingPoint):
            return .real(descriptor.doubleValue)
        case DescType(typeUnicodeText), DescType(typeChar):
            return descriptor.stringValue.map(EventValue.text) ?? unreadable
        case DescType(typeUTF8Text):
            return .text(String(decoding: descriptor.data, as: UTF8.self))
        case DescType(typeUTF16ExternalRepresentation):
            return String(data: descriptor.data, encoding: .utf16).map(EventValue.text) ?? unreadable
        case DescType(typeVersion):
            return shortVersion(of: descriptor.data).map(EventValue.text) ?? unreadable
        case DescType(typeLongDateTime):
            return descriptor.dateValue.map(EventValue.date) ?? unreadable
        case DescType(typeType):
            let code = Code(raw: descriptor.typeCodeValue)
            return code == missingValue ? .missing : .type(code)
        case DescType(typeEnumerated):
            return .enumerated(Code(raw: descriptor.enumCodeValue))
        case DescType(typeAEList):
            return .list(
                (0..<descriptor.numberOfItems).map { position in
                    descriptor.atIndex(position + 1).map(value(of:)) ?? .missing
                })
        case DescType(typeObjectSpecifier):
            return specifier(of: descriptor).map(EventValue.specifier) ?? unreadable
        case DescType(typeAERecord):
            return .record(
                (0..<descriptor.numberOfItems).map { position in
                    let key = descriptor.keywordForDescriptor(at: position + 1)
                    return RecordField(
                        Code(raw: key), descriptor.atIndex(position + 1).map(value(of:)) ?? .missing)
                })
        case DescType(typeQDRectangle):
            let words = words(of: descriptor, count: 4)
            guard words.count == 4 else { return unreadable }
            return .list([.integer(Int(words[1])), .integer(Int(words[0])), .integer(Int(words[3])), .integer(Int(words[2]))])
        default:
            return unreadable
        }
    }

    private static func shortVersion(of resource: Data) -> String? {
        let bytes = [UInt8](resource)
        let lengthOffset = 6
        guard bytes.count > lengthOffset else { return nil }
        let end = lengthOffset + 1 + Int(bytes[lengthOffset])
        guard end > lengthOffset + 1, bytes.count >= end else { return nil }
        return String(bytes: bytes[(lengthOffset + 1)..<end], encoding: .macOSRoman)
    }

    private static func wide(_ descriptor: NSAppleEventDescriptor) -> Int? {
        let bytes = [UInt8](descriptor.data)
        let signed = descriptor.descriptorType == DescType(typeSInt64)
        let unsigned = descriptor.descriptorType == DescType(typeUInt64)
        guard bytes.count == (signed || unsigned ? 8 : (descriptor.descriptorType == DescType(typeUInt16) ? 2 : 4))
        else { return nil }
        let magnitude = bytes.enumerated().reduce(UInt64(0)) { $0 | (UInt64($1.element) << UInt64(8 * $1.offset)) }
        if signed { return Int(exactly: Int64(bitPattern: magnitude)) }
        return Int(exactly: magnitude)
    }

    private static func words(of descriptor: NSAppleEventDescriptor, count: Int) -> [Int16] {
        let bytes = [UInt8](descriptor.data)
        guard bytes.count >= count * 2 else { return [] }
        return (0..<count).map { position in
            Int16(bitPattern: UInt16(bytes[position * 2]) | (UInt16(bytes[position * 2 + 1]) << 8))
        }
    }

    static func specifier(of descriptor: NSAppleEventDescriptor) -> Specifier? {
        guard
            let wanted = descriptor.forKeyword(objectDesiredClass),
            let form = descriptor.forKeyword(objectForm),
            let data = descriptor.forKeyword(objectData)
        else { return nil }
        let container: Specifier
        if let from = descriptor.forKeyword(objectContainer), from.descriptorType == DescType(typeObjectSpecifier) {
            guard let parent = specifier(of: from) else { return nil }
            container = parent
        } else {
            container = .application
        }
        let kind = Code(raw: wanted.typeCodeValue)
        switch Code(raw: form.enumCodeValue) {
        case formProperty:
            return .property(Code(raw: data.typeCodeValue), container)
        case formIndex:
            if data.descriptorType == DescType(typeAbsoluteOrdinal) { return .element(kind, .all, container) }
            return .element(kind, .index(Int(data.int32Value)), container)
        case formName:
            return data.stringValue.map { .element(kind, .name($0), container) }
        case formIdentifier:
            return .element(kind, .identifier(value(of: data)), container)
        default:
            return nil
        }
    }
}
