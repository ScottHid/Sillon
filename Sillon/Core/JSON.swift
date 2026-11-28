import Foundation

/// Lecture tolérante d'un JSON arbitraire. Les réponses InnerTube sont profondes et
/// instables, un décodage Codable strict casserait à chaque changement de schéma.
struct JSON {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw }

    init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        self.raw = object
    }

    subscript(key: String) -> JSON {
        JSON((raw as? [String: Any])?[key])
    }

    subscript(index: Int) -> JSON {
        guard let list = raw as? [Any], list.indices.contains(index) else { return JSON(nil) }
        return JSON(list[index])
    }

    /// Chemin pointé : "a.b.0.c"
    func at(_ path: String) -> JSON {
        var current = self
        for part in path.split(separator: ".") {
            if let index = Int(part) {
                current = current[index]
            } else {
                current = current[String(part)]
            }
        }
        return current
    }

    var string: String? { raw as? String }
    var int: Int? { (raw as? NSNumber)?.intValue }
    var bool: Bool? { (raw as? NSNumber)?.boolValue }
    var array: [JSON] { (raw as? [Any])?.map { JSON($0) } ?? [] }
    var exists: Bool { raw != nil && !(raw is NSNull) }

    /// Concatène les `runs` d'un objet texte YouTube.
    var runsText: String {
        self["runs"].array.compactMap { $0["text"].string }.joined()
    }

    /// Toutes les valeurs de `key` dans l'arbre, sans descendre dans une valeur trouvée.
    func findAll(_ key: String) -> [JSON] {
        var result: [JSON] = []
        collect(key, into: &result)
        return result
    }

    func first(_ key: String) -> JSON {
        findAll(key).first ?? JSON(nil)
    }

    private func collect(_ key: String, into result: inout [JSON]) {
        if let dictionary = raw as? [String: Any] {
            for (k, v) in dictionary {
                if k == key {
                    result.append(JSON(v))
                } else {
                    JSON(v).collect(key, into: &result)
                }
            }
        } else if let list = raw as? [Any] {
            for element in list {
                JSON(element).collect(key, into: &result)
            }
        }
    }
}
