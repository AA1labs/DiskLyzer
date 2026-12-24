/// Names come from the disk, so characters that could disguise them are written out.
enum DisplayText {
    static func escaped(_ text: String) -> String {
        text.unicodeScalars.reduce(into: "") { result, scalar in
            let category = scalar.properties.generalCategory
            let hidden = category == .control || category == .lineSeparator || category == .paragraphSeparator
                || scalar.properties.isBidiControl
            if !hidden {
                result.unicodeScalars.append(scalar)
            } else if scalar == "\n" || scalar == "\t" || scalar == "\r" {
                result += scalar.escaped(asASCII: true)
            } else {
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            }
        }
    }
}
