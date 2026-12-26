// The system starts an extension at NSExtensionMain, see Package.swift, which makes the class that Info.plist names.
// Nothing here runs.
import AutauCore
import AutauUnit
import Foundation
import Separation

@objc(AutauUnitViewController)
final class ExtensionViewController: UnitViewController {
    override nonisolated class var separator: HarmonicSeparator? { Separation.separator }
}
