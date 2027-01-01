# Site Tape

An iPhone app for measuring an outdoor site with ARKit (LiDAR mesh when the phone has it).
Drop named pins on the ground, read live distances, see a top-down plan, and export JSON + PNG.
Area mode: walk the corners of a surface (a poured slab, a section of street) to get its
area in m², measured along the slope. Saved areas are listed, added up, and multiplied by a
price per m². The area maths lives in `Sources/Geometry.swift` and is checked in CI by
`Tests/main.swift`.

Scan mode: walk the site with the LiDAR on and keep a coloured point cloud of everything within
about 5 m (ground, grass, rocks, slopes). Each scan saves as a PLY file with the walk path; the
Scans screen shows it in 3D and as a top-down picture with any pads from the same session, and
exports PLY + PNG + JSON. Storage and the top-down raster are in `Sources/PointCloud.swift`
(checked in CI); depth capture is in `Sources/ScanCapture.swift`.

Kitchen and bathroom planner (the Rooms button): scan a room with RoomPlan or type its size, type each
wall's length from a tape, then place cabinets and appliances along the walls to the centimetre.
Plan and wall views, door, window and water/drain/gas/outlet markers, a cabinet list with worktop
length, and PNG + CSV + JSON export. The Checks tab reports what cannot be built (overlaps, a unit
past the end of a wall, over a window, in a doorway, through the ceiling) and compares aisles, the
work triangle and worktop landing space with the NKBA Kitchen Planning Guidelines, and in a
bathroom the clear floor at a toilet, basin, shower or bath with the NKBA bathroom guidelines. All of that is
in `Sources/Kitchen.swift` (millimetres, no UIKit) and is checked in CI by `Tests/main.swift`.
A scan is good to a few cm, so the plan warns until every wall length has been typed in.

Photo of a drawing: sketch the room on paper with its measurements, photograph it and describe what
goes where. The photo goes to the asbuilt server's `/room-sketch`, which has Claude read it and returns
walls, openings and fixtures in millimetres, each marked as written on the drawing or estimated. The app
shows every number for you to confirm or correct before it creates the room (`Sources/SketchImport.swift`,
`KitchenPlan.fromSketch` in `Sources/Kitchen.swift`). Square-cornered rooms only.

AI designs and renders (`Sources/RoomDesign.swift`, server routes `/room-arrange` and `/room-render`):
- "Generate a design for me" (a room's menu) sends the room and your wishes and gets up to three layouts.
  New fixtures and appliances are real Home Depot Acapulco models at their real sizes, each layout comes
  with a lighting recommendation, and each is run through the Checks tab's rules before it is shown. The
  one you choose is saved as a new room.
- "Render this room to scale": the phone draws the measured room as plain boxes from a spot you pick
  (`Room3DView.guide`), and the image services turn that drawing into a realistic picture, so positions
  and sizes follow the plan. Each product's own catalogue photo is sent as the reference to copy. Google's
  and OpenAI's image models both answer when the server has both keys, to compare.
- "Design on a photo of the room" needs no plan: the server picks the models from a shortlist and edits
  the photo. Any model used can be swapped and the picture made again with the same layout. Not to scale.

Tiles (`Sources/Tiles.swift`, room menu "Floor and wall tiles"): optional for each surface. Pick a real
Interceramic tile for the floor, the walls, both or neither; the app works out the square metres (walls less
doors and windows, up to the height you set), adds the maker's allowance for cuts, rounds up to whole boxes
and prices them. A chosen tile goes into the exported list and into the to-scale render at its true size.

A scan and a drawing together: in a room's menu, "Add what is on a drawing" reads a photo of a drawing and lays
its fixtures onto the room's measured walls (the walls, doors and windows stay the measured ones), and "Scan this
room for its true size" does the reverse for a room that began as a drawing, saving the result as a new room. The
drawing is lined up by its walls and its doors and windows, whatever angle the scan sits at; a button turns it if that guess is wrong.

More stores: `tools/liverpool_catalog.py` (appliances, national price, no per-store stock) and
`tools/interceramic_tiles.py` (tiles, priced and stocked for the Chilpancingo and Acapulco areas) write
`Sources/Catalog/liverpool-guerrero.json` and `interceramic-tiles.json`. Interceramic's fixtures are not read:
their sizes are published only inside PDF sheets.

Made-to-measure cabinets (`Sources/Cabinets.swift`): each one is worked out board by board from its own sizes: sides,
floor, rails or top, back, shelves, dividers, doors or drawers with their hinges, handles, toe kick and worktop. The 3D
view (with "Open doors"), the wall view, the workshop sheet's drawings and its cut list all come from those same boards.
A cabinet that turns a corner is one box in L with a fixed curved panel; its doors hang where they open without meeting
the fridge or the wall. A size nobody has measured stays a letter, so the cut list reads "H − 14" and never a guess.
"How the cabinets are built" in Workshop sheet holds the usual values (16 mm board, 18 mm doors, 10 cm toe kick and so
on), and each cabinet's own sheet its doors, drawers and shelves. A sink's or hob's cabinet narrower than its maker asks
is widened out of the made-to-measure cabinet beside it (`KitchenPlan.widening`), never out of an appliance or a width
that was typed, and always says what changed.

Wall cabinets by finger (`Sources/WallCabinets.swift` for the rules, `Sources/StretchScreen.swift` for the touches): Add, Wall
cabinet offers the place over a fridge, beside it, or anywhere on a wall. In the wall view, and in the 3D view after "Move and
stretch" (which holds the view still), one finger carries the cabinet along, up and down its wall, a handle moves one edge, and two
fingers stretch width and height, or depth. The sizes show while the finger moves, in cm or inches; tapping one types it exactly.
Edges catch on neighbours, the ceiling and the fridge's air, and the magnet turns that off. Any size and place is allowed and
stays as the person left it: what overlaps, is too tall for the room or cannot be built is said in plain words, never refused. Undo and redo cover every change to the room.
Sizes and places set by eye print on the sheet as unconfirmed until they are typed or confirmed. A fridge's air is its maker's
(`KItem.air`), drawn dashed. A hung cabinet keeps its back 16 mm in for a pair of hangers, and the sheet gives its weight, what
the pair carries, and the fixing for the kind of wall (`KWallKind`), which is asked for until somebody has said it.

Colors, materials and hardware (`Sources/Finishes.swift`, "Look and hardware" in the app): the color, door, board,
edge banding, handle, hinge, drawer slide and worktop of every made-to-measure piece, for the whole room or one piece.
The 3D view, drilling, cut list, hardware list and workshop sheet all follow. Each one carries who decided it: the usual
value, the app's suggestion, or the person; the sheet prints in red whatever the person has not confirmed. "Suggest a
look" (`Sources/LookRules.swift`) fits nine looks to the room's appliances, size and use, and only shows one whose every
part can be cut and whose doors open. A wish in the person's own words is read by Apple's model on the phone
(`Sources/LookWriter.swift`, iOS 26 with Apple Intelligence; nothing is sent and it costs nothing), which may answer
only with words from the app's own lists; other phones match the words themselves.

Hinges and handles explained (`Sources/HardwareGuide.swift`): the app's own drawings of each part closed and open, its
drilling, screws, steps and adjusting, in English on screen and in Spanish on the sheet. Each number names where it was
read (Blum's 2022/2023 catalogue, Home Depot México's product pages); one that its maker does not publish stays open, to
be measured on the part, and is never filled in from another maker's. After every pick the app says what it changed:
boards to cut, hinge holes, handle holes, or only the looks (`KitchenPlan.changes(since:)`).

Parts from a store (`Sources/ShopParts.swift`, `Sources/PartSearchScreen.swift`): a hinge, handle or worktop is found at
Home Depot México by SKU, model or in plain words. A few are built in and need no connection; the rest comes from the
server's `/find-products` (asbuilt repository), asked only on a button because each new question costs money. A part is
drawn at its own sizes and named on the sheet with its SKU, price and the day it was read. What its page leaves out is
typed from the part, or listed on the sheet to be measured before any hole.

Closets, bookcases, TV units and desks (`Sources/Furniture.swift`) are worked out with the same boards, drawings and
sheet. The sheet asks for a professional where a piece hangs from a wall with its load or has to be tied back to one.

Measuring what is missing (`Sources/Measuring.swift`, `Sources/MeasureGuide.swift`, the "Measure" button): the guide lists
every number the cabinets and the workshop sheet rest on, shows on the wall where each is taken, and goes from one to the
next. Each wall is taken at the floor and at worktop height (and high up where something tall stands) and the cabinets go by
the shortest; the 60-80-100 cm diagonal says whether the corner is square. "Read wall with the camera" takes the wall's two
bottom corners and then each pipe, outlet and window where the line of sight meets the wall, so glass and pipes read too. A
camera or scan value is good to a few cm: it places things on the plan and never replaces a taped one, and the sheet's "De
dónde sale cada medida" page marks it in red until a tape or laser confirms it.

Something already bought ("Something I own" in Add, or in an item's own sheet): photograph the label, the box
or the product, or type its model. The phone reads the words and bar codes itself (`LabelScanner`, Apple's Vision,
nothing is sent), and `LabelReader` matches them against `Sources/Catalog/known-products.json` (products whose
makers' pages or boxes were read by hand) and then the store lists. The person sees the product in its shape with
each size and where it came from (printed, maker, store, typed, estimated), corrects it, and it takes the place of
the item drawn for it. Fridges, stoves, hobs, sinks, hoods, washers, dishwashers and microwaves are then drawn in
the 3D view from that model's features at its exact size (`KItem.productParts` in `Sources/OwnProducts.swift`,
`Sources/ProductShapes3D.swift`): doors, handles, dispenser, burners, dials, bowls. They are the app's own
drawings, so logos and fine curves are missing. For a model in none of the lists, "Look it up online" asks the
server's `/read-product` (asbuilt repository), and `/read-box` where the server does not have that yet.

Product catalogue: `tools/hd_catalog.py` reads The Home Depot México's public product search for
its two Acapulco stores and writes `Sources/Catalog/homedepot-acapulco.json` (bundled in the app):
tubs, shower enclosures, toilets, vanities, sinks, stoves, cooktops, hoods, fridges and washers
with the sizes each product page publishes, price and stock per store, and the page link. The Add
menu places a real model at its real size; the item keeps the SKU, the link and the stores' phone
numbers. Prices and stock are a snapshot, so re-run the script to refresh them.

Built by GitHub Actions (`.github/workflows/ios.yml`): XcodeGen generates the project from
`project.yml`, then an unsigned compile, then a signed archive uploaded to TestFlight.

Signing secrets (names only): APP_STORE_CONNECT_KEY_ID, APP_STORE_CONNECT_ISSUER_ID,
APP_STORE_CONNECT_PRIVATE_KEY, IOS_DIST_CERT_P12, IOS_DIST_CERT_PASSWORD, IOS_PROVISIONING_PROFILE.
The profile must be an App Store profile named "Site Tape App Store CI" for xyz.empowertours.sitetape.
