import Foundation

/// The bundled Office presets (formerly Resources/OfficePresets.json), embedded in code so the
/// Swift Package build needs no resource bundle.
extension OfficePresets {
    static let json = #"""
[
  {
    "bundleID": "com.microsoft.Powerpoint",
    "name": "PowerPoint",
    "isEnabled": true,
    "bindings": [
      {
        "title": "Align left",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Left"
            ]
          }
        }
      },
      {
        "title": "Align center",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Center"
            ]
          }
        }
      },
      {
        "title": "Align right",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Right"
            ]
          }
        }
      },
      {
        "title": "Align top",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Top"
            ]
          }
        }
      },
      {
        "title": "Align middle",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Middle"
            ]
          }
        }
      },
      {
        "title": "Align bottom",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Align Bottom"
            ]
          }
        }
      },
      {
        "title": "Distribute horizontally",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Distribute Horizontally"
            ]
          }
        }
      },
      {
        "title": "Distribute vertically",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Align",
              "Distribute Vertically"
            ]
          }
        }
      },
      {
        "title": "Group",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Group"
            ]
          }
        }
      },
      {
        "title": "Ungroup",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Ungroup"
            ]
          }
        }
      },
      {
        "title": "Bring to front",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Bring to Front"
            ]
          }
        }
      },
      {
        "title": "Send to back",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Arrange",
              "Send to Back"
            ]
          }
        }
      }
    ]
  },
  {
    "bundleID": "com.microsoft.Word",
    "name": "Word",
    "isEnabled": true,
    "bindings": [
      {
        "title": "Paste as plain text",
        "isEnabled": false,
        "action": {
          "keys": {
            "strokes": [
              {
                "keyCode": 9,
                "modifiers": 1703936
              }
            ]
          }
        }
      },
      {
        "title": "Heading 1",
        "isEnabled": false,
        "action": {
          "keys": {
            "strokes": [
              {
                "keyCode": 18,
                "modifiers": 1572864
              }
            ]
          }
        }
      },
      {
        "title": "Heading 2",
        "isEnabled": false,
        "action": {
          "keys": {
            "strokes": [
              {
                "keyCode": 19,
                "modifiers": 1572864
              }
            ]
          }
        }
      },
      {
        "title": "Heading 3",
        "isEnabled": false,
        "action": {
          "keys": {
            "strokes": [
              {
                "keyCode": 20,
                "modifiers": 1572864
              }
            ]
          }
        }
      },
      {
        "title": "Insert page break",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Insert",
              "Break",
              "Page Break"
            ]
          }
        }
      }
    ]
  },
  {
    "bundleID": "com.microsoft.Excel",
    "name": "Excel",
    "isEnabled": true,
    "bindings": [
      {
        "title": "Paste special (values)",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Edit",
              "Paste Special…"
            ]
          }
        }
      },
      {
        "title": "Number with 2 decimals",
        "isEnabled": false,
        "action": {
          "keys": {
            "strokes": [
              {
                "keyCode": 18,
                "modifiers": 393216
              }
            ]
          }
        }
      },
      {
        "title": "Insert row",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Insert",
              "Rows"
            ]
          }
        }
      },
      {
        "title": "Insert column",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Insert",
              "Columns"
            ]
          }
        }
      },
      {
        "title": "Autofit column width",
        "isEnabled": false,
        "action": {
          "menuPath": {
            "path": [
              "Format",
              "Column",
              "AutoFit Selection"
            ]
          }
        }
      }
    ]
  }
]
"""#
}
