// The system starts an extension at NSExtensionMain, see Package.swift, which makes the class that Info.plist names.
// Nothing here runs.
import AutauEditor
import AutauUnit
import Foundation
import Networks

@objc(AutauUnitViewController)
final class ExtensionViewController: UnitViewController {
    override nonisolated class var networks: Instrument.Networks { BundledNetworks.all }
}
