import AegisCore
import Foundation

extension MediaAPI {
    /// The plan of a house, as it was imported.
    public func housePlan(_ house: String) async throws -> Data {
        // The id goes into a path.
        guard HouseSpec.isValid(house) else { throw MediaAPIError.badID }
        guard let url = endpoint.apiURL("api/houses/\(house)/plan") else { throw MediaAPIError.badEndpoint }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        // Where somebody lives stays out of any cache on this device.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MediaAPIError.http(0) }
        guard http.statusCode == 200 else { throw MediaAPIError.http(http.statusCode) }
        return data
    }
}
