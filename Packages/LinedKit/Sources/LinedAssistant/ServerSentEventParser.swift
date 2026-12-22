/// Puts the lines of an event stream together to events.
///
/// The backend writes the data of an event on one line, so an event is complete with that line. The
/// empty line after it is not needed, which `URLSession`'s lines leave out.
struct ServerSentEventParser {
    struct Event: Equatable {
        let name: String
        let data: String
    }

    private var name = ""

    mutating func take(_ line: String) -> Event? {
        if let value = line.value(ofField: "event") {
            name = value
        } else if let data = line.value(ofField: "data") {
            defer { name = "" }
            return Event(name: name, data: data)
        }
        return nil
    }
}

private extension String {
    func value(ofField field: String) -> String? {
        guard hasPrefix(field + ":") else { return nil }
        let value = dropFirst(field.count + 1)
        return String(value.first == " " ? value.dropFirst() : value)
    }
}
