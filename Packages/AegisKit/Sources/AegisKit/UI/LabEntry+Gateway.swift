import AegisCore
import AegisFitness
import AegisScene
import SwiftUI

extension LabEntryView {
    /// Against the gateway: the vitals plugin on the owner's server, through
    /// the health upload.
    init(model: AppModel) {
        self.init(
            close: { model.showLabEntry = false }, demo: model.demoMode,
            footnote: "They go to the Health plugin on your Conduit server, in the category Labs. Your assistant cannot read that category until you switch it on there. To add from a photo or a PDF instead, give it to your assistant in the conversation: what it reads waits for you to confirm.",
            save: { [person = model.records] in await LabEntryView.gatewaySave($0, for: person) })
    }

    static func gatewaySave(_ entry: LabEntry, for person: RecordsPerson?) async -> Saved {
        guard let person else { return .problem(words(.unreachable(PersonalUploads.waiting))) }
        do {
            let receipt = try await GatewayHealthUploader(person: person).upload(entry.body())
            if receipt.ack.dropped > 0 {
                return .problem("Labs are switched off on the server, in the Sync and privacy tile, so nothing was saved.")
            }
            return .saved(entry.filled.count)
        } catch let error as HealthUploadError {
            return .problem(words(error))
        } catch {
            return .problem("It could not be sent. What you typed is still here.")
        }
    }

    static func words(_ error: HealthUploadError) -> String {
        let kept = " What you typed is still here."
        switch error {
        case .refused(let reason): return "The server did not take it: \(reason)." + kept
        case .notAllowed: return "This device's token may not add health data." + kept
        case .noPlugin: return "Your gateway has no vitals plugin that takes this." + kept
        case .notConfigured: return "Set up the connection to your gateway in Config first." + kept
        case .busy: return "The server is busy. Try again in a moment." + kept
        case .unreachable: return "Your gateway cannot be reached." + kept
        }
    }
}
