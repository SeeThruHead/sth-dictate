import Cocoa
import DictateCore

if let trigger = CommandLine.arguments.dropFirst().first.flatMap(Trigger.init(rawValue:)) {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name(trigger.notification), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

let app = NSApplication.shared
let controller = AppController()
app.setActivationPolicy(.accessory)
controller.launch()
app.run()
