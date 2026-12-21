#if os(macOS)
import CoreAudio
import XCTest
@testable import AegisKit

/// Which microphone Aegis opens: never AirPods while the Mac has another.
final class CaptureInputTests: XCTestCase {
    private let builtIn = AudioInputs.Candidate(id: 10, transport: kAudioDeviceTransportTypeBuiltIn)
    private let usb = AudioInputs.Candidate(id: 20, transport: kAudioDeviceTransportTypeUSB)
    private let airPods = AudioInputs.Candidate(id: 30, transport: kAudioDeviceTransportTypeBluetooth)
    private let le = AudioInputs.Candidate(id: 40, transport: kAudioDeviceTransportTypeBluetoothLE)
    private let virtual = AudioInputs.Candidate(id: 50, transport: kAudioDeviceTransportTypeVirtual)
    private let aggregate = AudioInputs.Candidate(id: 60, transport: kAudioDeviceTransportTypeAggregate)

    func testAirPodsDefaultFallsBackToTheMacsMicrophone() {
        XCTAssertEqual(AudioInputs.choose(defaultInput: airPods, inputs: [usb, airPods, builtIn]), builtIn.id)
        XCTAssertEqual(AudioInputs.choose(defaultInput: le, inputs: [le, builtIn]), builtIn.id)
    }

    func testQuietDefaultIsKept() {
        XCTAssertEqual(AudioInputs.choose(defaultInput: usb, inputs: [builtIn, usb, airPods]), usb.id)
        XCTAssertEqual(AudioInputs.choose(defaultInput: builtIn, inputs: [builtIn, airPods]), builtIn.id)
    }

    func testAnotherWiredInputWhenTheMacHasNoMicrophone() {
        // Lid closed: no built-in microphone.
        XCTAssertEqual(AudioInputs.choose(defaultInput: airPods, inputs: [airPods, virtual, usb]), usb.id)
    }

    func testNothingWhenEveryInputWouldDisturbPlayback() {
        XCTAssertNil(AudioInputs.choose(defaultInput: airPods, inputs: [airPods, virtual, aggregate]))
        XCTAssertNil(AudioInputs.choose(defaultInput: nil, inputs: []))
    }

    func testVirtualOrAggregateDefaultIsNotTrusted() {
        // An aggregate device can wrap the AirPods' microphone.
        XCTAssertEqual(AudioInputs.choose(defaultInput: aggregate, inputs: [aggregate, builtIn]), builtIn.id)
    }

    func testDefaultThatIsNoLongerConnectedIsIgnored() {
        XCTAssertEqual(AudioInputs.choose(defaultInput: usb, inputs: [airPods, builtIn]), builtIn.id)
    }
}
#endif
