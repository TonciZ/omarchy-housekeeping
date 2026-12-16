import QtQuick
import QtQuick.Window

// The plugin's icon: a vacuum cleaner with a face. One color, with the eyes cut out of the body,
// so it follows any theme. The drawing is on a 24 grid where 1.5 is one pixel at bar size.
Item {
  id: root
  property color color: "white"
  // "ok" smiles, "warn" looks at you, "alert" is angry, "asleep" has its eyes closed.
  property string mood: "ok"

  function eye(x, side) {
    var y = 12.5
    if (mood === "alert") return "M" + (x - side * 2.2) + " " + (y - 1) + "L" + (x + side * 1.9) + " " + (y + 1)
      + "V" + (y + 3) + "H" + (x - side * 1.5) + "Z"
    if (mood === "warn") return "M" + (x - 1.5) + " " + (y + 1.3) + "a1.5 1.8 0 1 1 3 0a1.5 1.8 0 1 1 -3 0Z"
    if (mood === "asleep") return "M" + (x - 2) + " " + (y + 1) + "h4v1.5h-4Z"
    return "M" + (x - 2.2) + " " + (y + 2) + "L" + x + " " + (y - 0.4) + "L" + (x + 2.2) + " " + (y + 2)
      + "L" + (x + 1.1) + " " + (y + 3) + "L" + x + " " + (y + 1.7) + "L" + (x - 1.1) + " " + (y + 3) + "Z"
  }

  Image {
    anchors.fill: parent
    readonly property string ink: String(Qt.rgba(root.color.r, root.color.g, root.color.b, 1))
    opacity: root.color.a
    cache: false
    sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
    source: "data:image/svg+xml;utf8," + encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="' + ink + '">'
      + '<path fill-rule="evenodd" d="M5 7.5H11.5a5 5 0 0 1 5 5V16a5 5 0 0 1 -5 5H5a5 5 0 0 1 -5 -5V12.5a5 5 0 0 1 5 -5Z'
      + root.eye(4.75, 1) + root.eye(11.75, -1) + '"/>'
      + '<circle cx="4" cy="21.7" r="2.3"/><circle cx="12.5" cy="21.7" r="2.3"/>'
      + '<path d="M18 24L18.8 19.5H23.2L24 24Z"/></g>'
      + '<path d="M14.25 9V5.5Q14.25 2.25 17.6 2.25Q21 2.25 21 5.5V19.6" fill="none" stroke="' + ink + '" stroke-width="1.8"/></svg>')
  }
}
