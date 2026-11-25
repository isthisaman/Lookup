// Prints the name of the app in front (checks.sh uses it to prove test apps never take focus).
import AppKit
print(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")
