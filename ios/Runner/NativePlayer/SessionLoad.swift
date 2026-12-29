import Foundation

/// The arguments of a `load` that this player can open: a Plex session's
/// playlist, whose address carries no credential.
struct SessionLoad {
  let url: URL
  let startPaused: Bool

  init?(_ arguments: [String: Any]) {
    guard let text = arguments["uri"] as? String, text.utf8.count <= 32_768,
      let parts = URLComponents(string: text), let url = parts.url,
      parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
      parts.user == nil, parts.password == nil,
      parts.queryItems?.contains(where: { $0.name.lowercased() == "x-plex-token" }) != true,
      !(arguments["plexToken"] is String), arguments["startSeconds"] == nil
    else { return nil }
    self.url = url
    startPaused = arguments["startPaused"] as? Bool ?? false
  }
}
