import Foundation
import MusicKit

@objc(JTCatalog)
final class JTCatalog: NSObject {
    @objc(fetch:completion:)
    static func fetch(_ song: String, completion: @escaping (Data?, String) -> Void) {
        Task { @MainActor in
            guard !song.isEmpty, song.allSatisfy({ $0.isNumber }), song != "0" else {
                completion(nil, "no catalog identifier")
                return
            }
            guard MusicAuthorization.currentStatus == .authorized else {
                completion(nil, "MusicKit unavailable")
                return
            }
            do {
                let country = try await MusicDataRequest.currentCountryCode
                guard country.count == 2 else { completion(nil, "missing storefront"); return }
                var parts = URLComponents()
                parts.scheme = "https"
                parts.host = "api.music.apple.com"
                parts.path = "/v1/catalog/\(country.lowercased())/songs/\(song)/lyrics"
                parts.queryItems = [URLQueryItem(name: "extend", value: "ttmlLocalizations")]
                guard let url = parts.url else { completion(nil, "invalid URL"); return }
                let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
                guard response.data.count < 6000000,
                      let json = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
                      let rows = json["data"] as? [[String: Any]],
                      let attrs = rows.first?["attributes"] as? [String: Any],
                      let text = (attrs["ttmlLocalizations"] ?? attrs["ttml"]) as? String else {
                    completion(nil, "no localized TTML")
                    return
                }
                completion(Data(text.utf8), "MusicKit TTML")
            } catch let error as MusicDataRequest.Error {
                let category = error.title.filter { $0.isLetter || $0 == " " }.prefix(60)
                completion(nil, "MusicKit HTTP \(error.status) \(category)")
            } catch {
                completion(nil, "MusicKit \((error as NSError).domain) \((error as NSError).code)")
            }
        }
    }
}
