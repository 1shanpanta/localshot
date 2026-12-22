import AppKit

/// The menu that gives the standard shortcuts a route to the field or window that has focus.
/// The app has no Dock icon, so the menu is on screen only while an alert is open.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        // AppKit shows the first submenu as the application menu.
        add(submenu: NSMenu(), to: main)

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Save", action: #selector(AnnotationView.saveDocument(_:)), keyEquivalent: "s")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(submenu: file, to: main)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: #selector(AnnotationView.undo(_:)), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(submenu: edit, to: main)

        return main
    }

    private static func add(submenu: NSMenu, to menu: NSMenu) {
        let item = NSMenuItem()
        item.submenu = submenu
        menu.addItem(item)
    }
}
