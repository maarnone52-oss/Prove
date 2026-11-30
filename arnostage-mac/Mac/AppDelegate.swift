import Cocoa
import WebKit

/// Finestra principale di ArnoStage PROVA per Mac e menu a tendina.
/// © 2026 Maurizio Arnone. Tutti i diritti riservati.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let controller = WebViewController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "ArnoStage PROVA"
        NSWindow.allowsAutomaticWindowTabbing = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 700, height: 480)
        window.backgroundColor = .black
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.center()
        window.setFrameAutosaveName("ArnoStageProvaWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ command: String,
                     _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(WebViewController.menuCommand(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        item.representedObject = command
        item.target = controller
        menu.addItem(item)
        return item
    }

    private func top(_ main: NSMenu, _ title: String, _ fill: (NSMenu) -> Void) -> NSMenu {
        let item = NSMenuItem()
        let menu = NSMenu(title: title)
        fill(menu)
        item.submenu = menu
        main.addItem(item)
        return menu
    }

    private func buildMenu() {
        let main = NSMenu()
        _ = top(main, "ArnoStage") { m in
            m.addItem(withTitle: "Informazioni su ArnoStage", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "Nascondi ArnoStage", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            m.addItem(.separator())
            m.addItem(withTitle: "Esci da ArnoStage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        _ = top(main, "Archivio") { m in
            add(m, "Ricarica l'app", "m:reload", "r")
            m.addItem(.separator())
            m.addItem(withTitle: "Chiudi finestra", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        }
        _ = top(main, "Modifica") { m in
            m.addItem(withTitle: "Taglia", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            m.addItem(withTitle: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            m.addItem(withTitle: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            m.addItem(withTitle: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        }
        let winMenu = top(main, "Finestra") { m in
            m.addItem(withTitle: "Contrai", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            m.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
            let full = m.addItem(withTitle: "Schermo intero", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            full.keyEquivalentModifierMask = [.command, .control]
        }
        NSApp.windowsMenu = winMenu
        NSApp.mainMenu = main
    }
}
