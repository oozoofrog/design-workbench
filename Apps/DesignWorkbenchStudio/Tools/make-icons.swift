#!/usr/bin/env swift
// Generates the multilayer Liquid Glass Icon Composer bundle (`AppIcon.icon`)
// for Design Studio (iOS / iPadOS / macOS).
// Run from anywhere: swift Apps/DesignWorkbenchStudio/Tools/make-icons.swift

import Foundation

struct Point {
    var x: Double
    var y: Double

    func rotated(around pivot: Point, degrees: Double) -> Point {
        let rad = degrees * .pi / 180.0
        let dx = x - pivot.x
        let dy = y - pivot.y
        let c = cos(rad)
        let s = sin(rad)
        return Point(
            x: pivot.x + dx * c - dy * s,
            y: pivot.y + dx * s + dy * c
        )
    }
}

func fmt(_ v: Double) -> String {
    String(format: "%.2f", v)
}

/// Builds a rounded-rectangle SVG `<path>` rotated around an arbitrary pivot,
/// avoiding SVG `transform` quirks so CoreSVG / Icon Composer computes exact bounds & specular edges.
func rotatedRoundedRectPath(
    x: Double,
    y: Double,
    width w: Double,
    height h: Double,
    radius rIn: Double,
    pivot: Point,
    degrees: Double
) -> String {
    let r = min(rIn, min(w, h) / 2.0)
    let k = 0.5522847498307936 * r

    func p(_ px: Double, _ py: Double) -> Point {
        Point(x: px, y: py).rotated(around: pivot, degrees: degrees)
    }

    let p0 = p(x + r, y)
    let p1 = p(x + w - r, y)
    let c1a = p(x + w - r + k, y)
    let c1b = p(x + w, y + r - k)
    let p2 = p(x + w, y + r)

    let p3 = p(x + w, y + h - r)
    let c2a = p(x + w, y + h - r + k)
    let c2b = p(x + w - r + k, y + h)
    let p4 = p(x + w - r, y + h)

    let p5 = p(x + r, y + h)
    let c3a = p(x + r - k, y + h)
    let c3b = p(x, y + h - r + k)
    let p6 = p(x, y + h - r)

    let p7 = p(x, y + r)
    let c4a = p(x, y + r - k)
    let c4b = p(x + r - k, y)

    return [
        "M \(fmt(p0.x)) \(fmt(p0.y))",
        "L \(fmt(p1.x)) \(fmt(p1.y))",
        "C \(fmt(c1a.x)) \(fmt(c1a.y)) \(fmt(c1b.x)) \(fmt(c1b.y)) \(fmt(p2.x)) \(fmt(p2.y))",
        "L \(fmt(p3.x)) \(fmt(p3.y))",
        "C \(fmt(c2a.x)) \(fmt(c2a.y)) \(fmt(c2b.x)) \(fmt(c2b.y)) \(fmt(p4.x)) \(fmt(p4.y))",
        "L \(fmt(p5.x)) \(fmt(p5.y))",
        "C \(fmt(c3a.x)) \(fmt(c3a.y)) \(fmt(c3b.x)) \(fmt(c3b.y)) \(fmt(p6.x)) \(fmt(p6.y))",
        "L \(fmt(p7.x)) \(fmt(p7.y))",
        "C \(fmt(c4a.x)) \(fmt(c4a.y)) \(fmt(c4b.x)) \(fmt(c4b.y)) \(fmt(p0.x)) \(fmt(p0.y))",
        "Z"
    ].joined(separator: " ")
}

func circlePath(cx: Double, cy: Double, r: Double) -> String {
    let k = 0.5522847498307936 * r
    return [
        "M \(fmt(cx)) \(fmt(cy - r))",
        "C \(fmt(cx + k)) \(fmt(cy - r)) \(fmt(cx + r)) \(fmt(cy - k)) \(fmt(cx + r)) \(fmt(cy))",
        "C \(fmt(cx + r)) \(fmt(cy + k)) \(fmt(cx + k)) \(fmt(cy + r)) \(fmt(cx)) \(fmt(cy + r))",
        "C \(fmt(cx - k)) \(fmt(cy + r)) \(fmt(cx - r)) \(fmt(cy + k)) \(fmt(cx - r)) \(fmt(cy))",
        "C \(fmt(cx - r)) \(fmt(cy - k)) \(fmt(cx - k)) \(fmt(cy - r)) \(fmt(cx)) \(fmt(cy - r))",
        "Z"
    ].joined(separator: " ")
}

/// Builds a precision CNC-knurled knob skirt (`lobes` trapezoidal-fluted teeth around `baseRadius`).
func cncKnurledDiskPath(cx: Double, cy: Double, baseRadius: Double, amplitude: Double, lobes: Int, steps: Int = 576) -> String {
    var parts: [String] = []
    for i in 0..<steps {
        let theta = (Double(i) / Double(steps)) * 2.0 * .pi
        // Softened square wave via tanh(1.8 * cos) gives crisp machined CNC flutes instead of floral waves.
        let wave = tanh(1.8 * cos(Double(lobes) * theta)) / tanh(1.8)
        let r = baseRadius + amplitude * wave
        let px = cx + r * cos(theta)
        let py = cy + r * sin(theta)
        parts.append("\(i == 0 ? "M" : "L") \(fmt(px)) \(fmt(py))")
    }
    parts.append("Z")
    return parts.joined(separator: " ")
}

func wrapSVG(_ body: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    \(body)
    </svg>
    """
}

// MARK: - Optically Centered Composition Geometry (1024x1024 Canvas)

// Shared physical through-hole rivet pivot binding all 3 fanned proposal swatch cards.
let fanPivot = Point(x: 344, y: 726)
let rivetHoleD = circlePath(cx: fanPivot.x, cy: fanPivot.y, r: 16.5)

let cardX = 278.0
let cardY = 182.0
let cardW = 396.0
let cardH = 592.0
let cardR = 52.0

let backAngle = -18.5
let midAngle = -7.5
let heroAngle = 3.2

// 1) Back Proposal Card (Proposal C — Studio Cobalt Blue, punched at shared rivet hole)
let backCardD = rotatedRoundedRectPath(
    x: cardX, y: cardY, width: cardW, height: cardH, radius: cardR,
    pivot: fanPivot, degrees: backAngle
)
let backCardSVG = wrapSVG("""
  <defs>
    <linearGradient id="bgCobalt" gradientUnits="userSpaceOnUse" x1="190" y1="200" x2="560" y2="780">
      <stop offset="0" stop-color="#3872F5"/>
      <stop offset="1" stop-color="#1944B5"/>
    </linearGradient>
  </defs>
  <path fill-rule="evenodd" d="\(backCardD) \(rivetHoleD)" fill="url(#bgCobalt)"/>
""")

// 2) Middle Proposal Card (Proposal B — Warm Saffron Gold, punched at shared rivet hole)
let midCardD = rotatedRoundedRectPath(
    x: cardX, y: cardY, width: cardW, height: cardH, radius: cardR,
    pivot: fanPivot, degrees: midAngle
)
let midCardSVG = wrapSVG("""
  <defs>
    <linearGradient id="bgAmber" gradientUnits="userSpaceOnUse" x1="240" y1="185" x2="630" y2="775">
      <stop offset="0" stop-color="#FFC043"/>
      <stop offset="1" stop-color="#DF8310"/>
    </linearGradient>
  </defs>
  <path fill-rule="evenodd" d="\(midCardD) \(rivetHoleD)" fill="url(#bgAmber)"/>
""")

// 3) Front Hero Swatch Card (Proposal A — Warm Porcelain Stock, punched at shared rivet hole)
let heroBodyD = rotatedRoundedRectPath(
    x: cardX, y: cardY, width: cardW, height: cardH, radius: cardR,
    pivot: fanPivot, degrees: heroAngle
)
let heroCardSVG = wrapSVG("""
  <defs>
    <linearGradient id="heroPaper" gradientUnits="userSpaceOnUse" x1="315" y1="180" x2="640" y2="780">
      <stop offset="0" stop-color="#FFFDF9"/>
      <stop offset="1" stop-color="#EAE4D7"/>
    </linearGradient>
  </defs>
  <path fill-rule="evenodd" d="\(heroBodyD) \(rivetHoleD)" fill="url(#heroPaper)"/>
""")

// Hero primary color field (Braun Vermilion / International Orange)
let heroSwatchD = rotatedRoundedRectPath(
    x: cardX + 34, y: cardY + 34, width: cardW - 68, height: 312, radius: 30,
    pivot: fanPivot, degrees: heroAngle
)
let heroSwatchSVG = wrapSVG("""
  <defs>
    <linearGradient id="heroVermilion" gradientUnits="userSpaceOnUse" x1="310" y1="215" x2="635" y2="525">
      <stop offset="0" stop-color="#FB693A"/>
      <stop offset="1" stop-color="#D83E17"/>
    </linearGradient>
  </defs>
  <path d="\(heroSwatchD)" fill="url(#heroVermilion)"/>
""")

// Hero secondary token specimen chip + machined stainless eyelet grommet ring around the shared through-hole.
// Positioned cleanly inside the lower-left porcelain margin with generous clearance from the Dial Collar rim.
let subChip1D = rotatedRoundedRectPath(
    x: cardX + 34, y: cardY + 376, width: 100, height: 64, radius: 18,
    pivot: fanPivot, degrees: heroAngle
)
let grommetOuterD = circlePath(cx: fanPivot.x, cy: fanPivot.y, r: 28.5)
let grommetInnerD = circlePath(cx: fanPivot.x, cy: fanPivot.y, r: 16.5)

let heroSubChipPrimarySVG = wrapSVG("""
  <path d="\(subChip1D)" fill="#202838"/>
""")

let heroSubChipMutedSVG = wrapSVG("""
  <path fill-rule="evenodd" d="\(grommetOuterD) \(grommetInnerD)" fill="#8E97A8"/>
""")

// MARK: - Foreground Tactile Rotary Dial Hardware Assembly

let dialCenter = Point(x: 654, y: 642)
let collarRadius = 226.0
let wellRadius = 172.0

// Group 1 (Single-material layers so Dark & Tinted specializations preserve full 3D depth!)
let collarPathD = circlePath(cx: dialCenter.x, cy: dialCenter.y, r: collarRadius)
let dialCollarSVG = wrapSVG("""
  <defs>
    <linearGradient id="collarGrad" gradientUnits="userSpaceOnUse" x1="470" y1="440" x2="845" y2="845">
      <stop offset="0" stop-color="#F9FBFE"/>
      <stop offset="1" stop-color="#CDD5E2"/>
    </linearGradient>
  </defs>
  <path d="\(collarPathD)" fill="url(#collarGrad)"/>
""")

let recessWellD = circlePath(cx: dialCenter.x, cy: dialCenter.y, r: wellRadius)
let dialWellSVG = wrapSVG("""
  <defs>
    <linearGradient id="wellGrad" gradientUnits="userSpaceOnUse" x1="505" y1="490" x2="805" y2="795">
      <stop offset="0" stop-color="#11151E"/>
      <stop offset="1" stop-color="#222938"/>
    </linearGradient>
  </defs>
  <path d="\(recessWellD)" fill="url(#wellGrad)"/>
""")

// Precision radial detent ticks around the collar skirt
let activePointerDeg = -38.0
let tickAngles: [Double] = [-218, -182, -146, -110, -74, -38, -2, 34]
var tickPaths: [String] = []
for deg in tickAngles {
    if abs(deg - activePointerDeg) < 0.1 { continue }
    let isMajor = (deg == -182 || deg == -110 || deg == -2)
    let tickW = isMajor ? 22.0 : 15.0
    let tickH = 9.5
    let radialCenter = 199.0
    let rectX = dialCenter.x + radialCenter - tickW / 2.0
    let rectY = dialCenter.y - tickH / 2.0
    let d = rotatedRoundedRectPath(
        x: rectX, y: rectY, width: tickW, height: tickH, radius: 4.75,
        pivot: dialCenter, degrees: deg
    )
    tickPaths.append(d)
}
let dialScaleSVG = wrapSVG("""
  <path d="\(tickPaths.joined(separator: " "))" fill="#5D687D"/>
""")

// Group 0: 48-Flute CNC Knurled Skirt + Chamfered Bevel Rim + Concave Brushed Dish + Braun Orange Slot
let knurlSkirtD = cncKnurledDiskPath(
    cx: dialCenter.x,
    cy: dialCenter.y,
    baseRadius: 154.0,
    amplitude: 3.4,
    lobes: 48
)
let dialSkirtSVG = wrapSVG("""
  <defs>
    <linearGradient id="skirtGrad" gradientUnits="userSpaceOnUse" x1="515" y1="495" x2="795" y2="790">
      <stop offset="0" stop-color="#3C465A"/>
      <stop offset="1" stop-color="#171C26"/>
    </linearGradient>
  </defs>
  <path d="\(knurlSkirtD)" fill="url(#skirtGrad)"/>
""")

let capChamferD = circlePath(cx: dialCenter.x, cy: dialCenter.y, r: 136.0)
let dialChamferSVG = wrapSVG("""
  <defs>
    <linearGradient id="capRimGrad" gradientUnits="userSpaceOnUse" x1="525" y1="510" x2="780" y2="770">
      <stop offset="0" stop-color="#525E77"/>
      <stop offset="1" stop-color="#202634"/>
    </linearGradient>
  </defs>
  <path d="\(capChamferD)" fill="url(#capRimGrad)"/>
""")

let capDishD = circlePath(cx: dialCenter.x, cy: dialCenter.y, r: 112.0)
let dialDishSVG = wrapSVG("""
  <defs>
    <linearGradient id="capFaceGrad" gradientUnits="userSpaceOnUse" x1="550" y1="535" x2="760" y2="750">
      <stop offset="0" stop-color="#252D3D"/>
      <stop offset="1" stop-color="#3A455B"/>
    </linearGradient>
  </defs>
  <path d="\(capDishD)" fill="url(#capFaceGrad)"/>
""")

// Braun International Orange indicator slot on the knob + matching active detent pip on the collar!
let slotW = 58.0
let slotH = 19.0
let slotD = rotatedRoundedRectPath(
    x: dialCenter.x + 42.0,
    y: dialCenter.y - slotH / 2.0,
    width: slotW,
    height: slotH,
    radius: slotH / 2.0,
    pivot: dialCenter,
    degrees: activePointerDeg
)
let activePipCenter = Point(x: dialCenter.x + 199.0, y: dialCenter.y)
    .rotated(around: dialCenter, degrees: activePointerDeg)
let activePipD = circlePath(cx: activePipCenter.x, cy: activePipCenter.y, r: 11.0)

let dialPointerSVG = wrapSVG("""
  <defs>
    <linearGradient id="pointerOrange" gradientUnits="userSpaceOnUse" x1="655" y1="535" x2="795" y2="625">
      <stop offset="0" stop-color="#FF7E42"/>
      <stop offset="1" stop-color="#EE4C1D"/>
    </linearGradient>
  </defs>
  <path d="\(slotD) \(activePipD)" fill="url(#pointerOrange)"/>
""")

// MARK: - Write AppIcon.icon Bundle

let scriptURL = URL(fileURLWithPath: #filePath)
let appDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let iconBundleURL = appDir
    .appendingPathComponent("DesignWorkbenchStudio")
    .appendingPathComponent("AppIcon.icon")
let assetsURL = iconBundleURL.appendingPathComponent("Assets")

let fm = FileManager.default
if fm.fileExists(atPath: iconBundleURL.path) {
    try fm.removeItem(at: iconBundleURL)
}
try fm.createDirectory(at: assetsURL, withIntermediateDirectories: true)

let svgFiles: [(String, String)] = [
    ("01-dial-pointer.svg", dialPointerSVG),
    ("02-dial-dish.svg", dialDishSVG),
    ("03-dial-chamfer.svg", dialChamferSVG),
    ("04-dial-skirt.svg", dialSkirtSVG),
    ("05-dial-well.svg", dialWellSVG),
    ("06-dial-scale.svg", dialScaleSVG),
    ("07-dial-collar.svg", dialCollarSVG),
    ("08-hero-chip-dark.svg", heroSubChipPrimarySVG),
    ("09-hero-chip-muted.svg", heroSubChipMutedSVG),
    ("10-hero-swatch.svg", heroSwatchSVG),
    ("11-hero-card.svg", heroCardSVG),
    ("12-mid-card.svg", midCardSVG),
    ("13-back-card.svg", backCardSVG)
]

for (name, content) in svgFiles {
    try content.write(to: assetsURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
}

// Maximum 4 groups per Apple HIG / Icon Composer specification.
// Every single SVG file is a distinct material surface so Default, Dark, Clear, and Tinted
// appearances preserve full multi-level luminance contrast without flattening.
let iconJSON = """
{
  "fill" : {
    "linear-gradient" : [
      "display-p3:0.940,0.949,0.965,1",
      "display-p3:0.792,0.818,0.862,1"
    ]
  },
  "fill-specializations" : [
    {
      "appearance" : "dark",
      "value" : {
        "linear-gradient" : [
          "display-p3:0.132,0.150,0.192,1",
          "display-p3:0.068,0.078,0.105,1"
        ]
      }
    },
    {
      "appearance" : "tinted",
      "value" : {
        "linear-gradient" : [
          "extended-srgb:0.155,0.155,0.155,1",
          "extended-srgb:0.080,0.080,0.080,1"
        ]
      }
    }
  ],
  "groups" : [
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:1.000,1.000,1.000,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "01-dial-pointer.svg",
          "name" : "Indicator Slot & Active Detent"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.195,0.228,0.298,1",
                  "display-p3:0.275,0.320,0.408,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "linear-gradient" : [
                  "extended-srgb:0.250,0.250,0.250,1",
                  "extended-srgb:0.340,0.340,0.340,1"
                ]
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "02-dial-dish.svg",
          "name" : "Concave Cap Dish"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.380,0.435,0.540,1",
                  "display-p3:0.175,0.205,0.270,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "linear-gradient" : [
                  "extended-srgb:0.460,0.460,0.460,1",
                  "extended-srgb:0.220,0.220,0.220,1"
                ]
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "03-dial-chamfer.svg",
          "name" : "Chamfered Cap Bevel"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.295,0.342,0.432,1",
                  "display-p3:0.130,0.155,0.205,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.200,0.200,0.200,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "04-dial-skirt.svg",
          "name" : "CNC Knurled Skirt"
        }
      ],
      "lighting" : "combined",
      "name" : "Rotary Knob",
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.48
      },
      "specular" : true,
      "translucency" : {
        "enabled" : false,
        "value" : 0.0
      }
    },
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.062,0.074,0.102,1",
                  "display-p3:0.105,0.125,0.168,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.115,0.115,0.115,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "05-dial-well.svg",
          "name" : "Recessed Dial Well"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "solid" : "display-p3:0.650,0.705,0.800,1"
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.360,0.360,0.360,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "06-dial-scale.svg",
          "name" : "Calibration Detents"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.285,0.328,0.412,1",
                  "display-p3:0.180,0.208,0.270,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "linear-gradient" : [
                  "extended-srgb:0.840,0.840,0.840,1",
                  "extended-srgb:0.660,0.660,0.660,1"
                ]
              }
            }
          ],
          "glass" : true,
          "hidden" : false,
          "image-name" : "07-dial-collar.svg",
          "name" : "Dial Bezel Collar"
        }
      ],
      "lighting" : "combined",
      "name" : "Dial Collar",
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.42
      },
      "specular" : true,
      "translucency" : {
        "enabled" : true,
        "value" : 0.14
      }
    },
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "solid" : "display-p3:0.800,0.840,0.910,1"
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.380,0.380,0.380,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "08-hero-chip-dark.svg",
          "name" : "Primary Token Sub-Chip"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "solid" : "display-p3:0.510,0.565,0.665,1"
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.560,0.560,0.560,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "09-hero-chip-muted.svg",
          "name" : "Secondary Sub-Chip & Grommet"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.300,0.300,0.300,1"
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "10-hero-swatch.svg",
          "name" : "Vermilion Swatch Field"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "dark",
              "value" : {
                "linear-gradient" : [
                  "display-p3:0.250,0.288,0.365,1",
                  "display-p3:0.178,0.208,0.268,1"
                ]
              }
            },
            {
              "appearance" : "tinted",
              "value" : {
                "linear-gradient" : [
                  "extended-srgb:0.930,0.930,0.930,1",
                  "extended-srgb:0.810,0.810,0.810,1"
                ]
              }
            }
          ],
          "glass" : false,
          "hidden" : false,
          "image-name" : "11-hero-card.svg",
          "name" : "Hero Specimen Card"
        }
      ],
      "lighting" : "combined",
      "name" : "Hero Swatch Card",
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.36
      },
      "specular" : true,
      "translucency" : {
        "enabled" : false,
        "value" : 0.0
      }
    },
    {
      "layers" : [
        {
          "fill-specializations" : [
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.600,0.600,0.600,1"
              }
            }
          ],
          "glass" : true,
          "hidden" : false,
          "image-name" : "12-mid-card.svg",
          "name" : "Saffron Proposal Card"
        },
        {
          "fill-specializations" : [
            {
              "appearance" : "tinted",
              "value" : {
                "solid" : "extended-srgb:0.380,0.380,0.380,1"
              }
            }
          ],
          "glass" : true,
          "hidden" : false,
          "image-name" : "13-back-card.svg",
          "name" : "Cobalt Proposal Card"
        }
      ],
      "lighting" : "individual",
      "name" : "Proposal Fan Deck",
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.30
      },
      "specular" : true,
      "translucency" : {
        "enabled" : true,
        "value" : 0.16
      }
    }
  ],
  "supported-platforms" : {
    "squares" : "shared"
  }
}
"""

try iconJSON.write(to: iconBundleURL.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
print("Generated AppIcon.icon with \(svgFiles.count) vector layers at \(iconBundleURL.path)")
