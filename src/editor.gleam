//// The draw-function code pane: the CodeMirror FFI glue and the side-by-side
//// panel view. app wires the editor's messages through the generic msg-typed
//// helpers here, so this module never depends back on app.

import gleam/list
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

// ── CodeMirror FFI ──────────────────────────────────────────────────────────

@external(javascript, "./editor_ffi.mjs", "mountEditor")
fn do_mount(text: String, on_change: fn(String) -> Nil) -> Nil

/// Mount a CodeMirror editor showing text, routing every edit through on_change.
/// Mounting tears down any previous editor itself, so re-mounting just calls this
/// again — there is no separate unmount.
/// Mounting an editor doesn't change the animation. To animate the text in a
/// new editor, the caller has to update the animation too.
pub fn mount(text: String, on_change: fn(String) -> msg) -> Effect(msg) {
  effect.from(fn(dispatch) { do_mount(text, fn(t) { dispatch(on_change(t)) }) })
}

// ── View ──────────────────────────────────────────────────────────────────────

/// The code panel that sits beside the drawing: the live editor, a Guide of
/// shapes/Path/draw (extension #8), and Built-ins. The latest code that runs is
/// rendered continuously, so there is no explicit apply step.
/// `header_menus` sits in the header (template, line weight, particles, cursor).
pub fn view_panel(on_collapse: msg, header_menus: Element(msg)) -> Element(msg) {
  html.div([attr.class("code-panel")], [
    html.div([attr.class("code-header")], [
      html.span([attr.class("code-title")], [html.text("draw code")]),
      header_menus,
      html.button(
        [
          attr.class("icon-btn"),
          attr.attribute("title", "Hide code"),
          event.on_click(on_collapse),
        ],
        [html.text("⟨")],
      ),
    ]),
    // The editor fills this wrapper.
    html.div([attr.class("code-editor-wrap")], [
      // CodeMirror mounts into this node (see mount). It is rendered as
      // unsafe_raw_html with constant empty content so Lustre never
      // re-patches it and the editor DOM survives re-renders.
      element.unsafe_raw_html(
        "",
        "div",
        [attr.id("code-editor"), attr.class("code-editor")],
        "",
      ),
    ]),
    html.div([attr.class("reference-panels")], [
      view_guide_panel(),
      view_reference_panel(),
    ]),
  ])
}

// ── Shared reference entry ──────────────────────────────────────────────────

// One named argument under a signature (shown as a coloured bullet in Guide).
type RefParam {
  RefParam(name: String, description: String)
}

// One entry in a reference panel: a signature (monospace), a plain-English
// description, and optional argument bullets.
type RefEntry {
  RefEntry(signature: String, description: String, params: List(RefParam))
}

fn ref_param_item(p: RefParam) -> Element(msg) {
  html.li([attr.class("reference-param")], [
    html.code([attr.class("reference-param-name")], [html.text(p.name)]),
    html.text(" — "),
    html.span([attr.class("reference-param-desc")], [html.text(p.description)]),
  ])
}

fn ref_entry_view(e: RefEntry) -> Element(msg) {
  let params = case e.params {
    [] -> element.none()
    ps ->
      html.ul(
        [attr.class("reference-params")],
        list.map(ps, ref_param_item),
      )
  }
  html.div([attr.class("reference-entry")], [
    html.div([attr.class("reference-row")], [
      html.code([attr.class("reference-sig")], [html.text(e.signature)]),
      html.span([attr.class("reference-desc")], [html.text(e.description)]),
    ]),
    params,
  ])
}

fn ref_group(title: String, entries: List(RefEntry)) -> Element(msg) {
  html.div([attr.class("reference-group")], [
    html.div([attr.class("reference-group-title")], [html.text(title)]),
    html.div(
      [attr.class("reference-rows")],
      list.map(entries, ref_entry_view),
    ),
  ])
}

// ── Guide (extension #8): how to draw every shape ───────────────────────────

fn guide_draw() -> List(RefEntry) {
  [
    RefEntry(
      "fn draw(shape_slider: Int) -> List(Path)",
      "your program's entry point: called whenever the code or shape slider changes; return the list of Paths to animate on the canvas",
      [
        RefParam(
          "shape_slider",
          "integer in [0, 100] from the shape slider — use it to change size, count, or timing of your drawing",
        ),
        RefParam(
          "return value",
          "a List(Path); each Path schedules one shape to appear over a time window; empty list clears the canvas",
        ),
      ],
    ),
  ]
}

fn guide_point() -> List(RefEntry) {
  [
    RefEntry(
      "Point(x: Int, y: Int)",
      "a position in world coordinates used by every shape",
      [
        RefParam(
          "x",
          "horizontal position; 0 is the canvas centre; positive x goes right (about -500…500 fits the view)",
        ),
        RefParam(
          "y",
          "vertical position; 0 is the canvas centre; positive y goes downward",
        ),
      ],
    ),
  ]
}

fn guide_path() -> List(RefEntry) {
  [
    RefEntry(
      "Path(shape, start: Int, end: Int, thickness: Int)",
      "schedules a shape to be drawn; wrap any Shape in a Path to put it on the canvas",
      [
        RefParam(
          "shape",
          "the geometry to draw (Line, Circle, Square, …) — see Shapes below",
        ),
        RefParam(
          "start",
          "time in tenths of a second when this path begins revealing (0 = immediately)",
        ),
        RefParam(
          "end",
          "time in tenths of a second when the path is fully drawn; if end <= start, it appears instantly at start",
        ),
        RefParam(
          "thickness",
          "stroke width in world units (same coordinate system as Point)",
        ),
      ],
    ),
  ]
}

fn guide_shapes() -> List(RefEntry) {
  [
    RefEntry(
      "Line(start: Point, end: Point)",
      "straight segment from start to end; stroke colour is white",
      [
        RefParam("start", "Point where the line begins"),
        RefParam("end", "Point where the line ends"),
      ],
    ),
    RefEntry(
      "ColorLine(start: Point, end: Point, color: String)",
      "same as Line, but with an explicit CSS colour (e.g. \"red\" or \"#89ddff\")",
      [
        RefParam("start", "Point where the line begins"),
        RefParam("end", "Point where the line ends"),
        RefParam("color", "CSS colour string for the stroke"),
      ],
    ),
    RefEntry(
      "Quad(start: Point, control: Point, end: Point, color: String)",
      "quadratic Bézier curve from start to end, bent toward control; color optional (default white)",
      [
        RefParam("start", "curve start Point"),
        RefParam(
          "control",
          "Point that pulls the curve (not necessarily on the stroke)",
        ),
        RefParam("end", "curve end Point"),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
    RefEntry(
      "Circle(center: Point, radius: Int, color: String)",
      "circle around center; color is optional and defaults to white",
      [
        RefParam("center", "Point at the middle of the circle"),
        RefParam("radius", "distance from center to the rim"),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
    RefEntry(
      "Ellipse(center: Point, major_axis: Int, minor_axis: Int, color: String)",
      "axis-aligned ellipse; color optional (default white)",
      [
        RefParam("center", "Point at the middle of the ellipse"),
        RefParam("major_axis", "semi-axis along x (half the full width)"),
        RefParam("minor_axis", "semi-axis along y (half the full height)"),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
    RefEntry(
      "Triangle(center: Point, circumradius: Int, color: String)",
      "equilateral triangle around center; color optional (default white)",
      [
        RefParam("center", "Point at the triangle's centre"),
        RefParam(
          "circumradius",
          "distance from center to each vertex (centre-to-corner)",
        ),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
    RefEntry(
      "Square(center: Point, radius: Int, color: String)",
      "axis-aligned square around center; color optional (default white)",
      [
        RefParam("center", "Point at the square's centre"),
        RefParam(
          "radius",
          "half-diagonal: distance from center to a corner (not half the side length)",
        ),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
    RefEntry(
      "Rectangle(center: Point, length: Int, width: Int, color: String)",
      "axis-aligned rectangle around center; color optional (default white)",
      [
        RefParam("center", "Point at the rectangle's centre"),
        RefParam("length", "full horizontal size (width along x)"),
        RefParam("width", "full vertical size (height along y)"),
        RefParam("color", "optional CSS colour; omit for white"),
      ],
    ),
  ]
}

/// Shape / Path / draw documentation (extension #8). Same <details> pattern as
/// Built-ins so it needs no model state.
fn view_guide_panel() -> Element(msg) {
  html.details(
    [
      attr.class("reference guide"),
      attr.attribute("data-test-id", "shape-guide"),
    ],
    [
      html.summary([attr.class("reference-summary")], [html.text("Guide")]),
      html.div([attr.class("reference-body")], [
        ref_group("draw", guide_draw()),
        ref_group("Point", guide_point()),
        ref_group("Path", guide_path()),
        ref_group("Shapes", guide_shapes()),
      ]),
    ],
  )
}

// ── Built-in reference ──────────────────────────────────────────────────────

fn inputs() -> List(RefEntry) {
  [
    RefEntry("shape_slider: Int", "the shape slider value, in [0, 100]", []),
  ]
}

fn functions() -> List(RefEntry) {
  [
    RefEntry(
      "random(min: Int, max: Int) -> Int",
      "a random int in [min, max)",
      [],
    ),
    RefEntry("abs(n: Int) -> Int", "the absolute value of `n`", []),
  ]
}

// The gleam/list functions the language supports, under their real names. A
// fn(...) below is any function: a fn(x) { ... } written on the spot, a
// helper's name, or a capture like add(1, _).
fn list_functions() -> List(RefEntry) {
  [
    RefEntry(
      "list.map(list, fn(a) -> b) -> List(b)",
      "each element through `fn`",
      [],
    ),
    RefEntry(
      "list.filter(list, fn(a) -> Bool) -> List(a)",
      "only the elements `fn` says True to",
      [],
    ),
    RefEntry(
      "list.append(list, list) -> List(a)",
      "one list after the other",
      [],
    ),
    RefEntry("list.length(list) -> Int", "the number of elements", []),
    RefEntry(
      "list.flatten(List(List(a))) -> List(a)",
      "the inner lists, end to end",
      [],
    ),
  ]
}

// A collapsible panel of the inputs and built-ins available to draw, with
// their types/signatures. Uses native <details>/<summary> so it needs no model
// state, and starts collapsed to leave more room for the editor.
fn view_reference_panel() -> Element(msg) {
  html.details([attr.class("reference")], [
    html.summary([attr.class("reference-summary")], [
      html.text("Built-ins"),
    ]),
    html.div([attr.class("reference-body")], [
      ref_group("Inputs", inputs()),
      ref_group("Functions", functions()),
      ref_group("Lists", list_functions()),
    ]),
  ])
}
