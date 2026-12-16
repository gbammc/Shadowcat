import Foundation
import NetworkExtension

NEProvider.startSystemExtensionMode()
let commandListener = NSXPCListener(machServiceName: TunnelConfiguration.systemExtensionMachService)
commandListener.delegate = SystemTunnelCommandService.shared
commandListener.resume()
dispatchMain()
