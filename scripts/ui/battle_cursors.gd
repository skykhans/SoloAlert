extends RefCounted

const WRENCH := """
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">
  <path d="M4 3 L4 10 L10 12 L13 8 L9 2 C16 1 20 7 18 13
    L29 23 C33 28 27 33 23 29 L12 18 C5 20 -1 11 4 3Z"
    fill="#e4eff6" stroke="#0a1724" stroke-width="2" stroke-linejoin="round"/>
  <path d="M3 10 Q6 17 13 14 L26 27" stroke="#839aa8" fill="none" stroke-width="2"/>
  <path d="M16 19 L25 27" stroke="#142533" stroke-width="6" stroke-linecap="round"/>
  <path d="M16 19 L25 27" stroke="#ffbf43" stroke-width="3.5" stroke-linecap="round"/>
  <circle cx="26" cy="27" r="1.4" fill="#12202b"/>
</svg>"""

const BASE := """
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">
  <g stroke="#0a1724" stroke-width="2" stroke-linejoin="round">
    <path d="M1 14 L16 6 L31 14 V20 L16 29 L1 20Z" fill="#84929a"/>
    <path d="M1 14 L16 6 L31 14 L16 23Z" fill="#dbe6eb"/>
    <path d="M16 23 V29 L31 20 V14Z" fill="#485769"/>
    <path d="M7 14 L16 9 L25 14 L16 19Z" fill="#5af397" stroke-width="1.5"/>
    <path d="M16 1 V12 M11 8 L16 13 L21 8" stroke-width="5" fill="none"/>
    <path d="M16 1 V12 M11 8 L16 13 L21 8" stroke="#ffd15c" fill="none"/>
  </g>
</svg>"""

static func texture(svg: String) -> ImageTexture:
	var image := Image.new()
	image.load_svg_from_string(svg)
	return ImageTexture.create_from_image(image)

static var wrench := texture(WRENCH)
static var blocked_wrench := texture(WRENCH.replace("</svg>", """
  <circle cx="24" cy="24" r="7" fill="#b62021" stroke="#14171d" stroke-width="2"/>
  <path d="M20 20 L28 28 M28 20 L20 28" stroke="white" stroke-width="2"/>
</svg>"""))
static var base := texture(BASE)
