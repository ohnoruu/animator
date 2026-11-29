//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import examples
import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = ""

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

const default_code =
  "fn draw(shape_slider: Int) -> List(Path) {\n  [\n    Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2),    \n]\n}\n"

const default_drawing = "Default"

/// Stroke style for the canvas. Does not change draw's geometry — only how
/// polylines are painted (solid / dotted / dashed via setLineDash).
pub type LinePattern {
  Regular
  Dotted
  Dashed
}

/// Character that rides each stroke tip (emoji on the canvas). None disables it.
pub type DrawCursor {
  NoCursor
  Cat
  Dog
  Bug
}

/// Trail particles left behind the stroke tip (extension #3).
pub type TrailEffect {
  NoTrail
  TrailCircles
  TrailTriangles
  TrailSquares
}

/// UI / editor color scheme (extension #5). Applied as a CSS class on `.app`.
pub type EditorTheme {
  ThemeDefault
  ThemeAyu
  ThemeMonokaiPro
  ThemeTokyoNight
  ThemeSynthwave84
  ThemeNightOwl
  ThemeCobalt2
  ThemeNoctis
  ThemePinkCatBoo
  ThemeNebula
}

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    output: String,
    // Value passed to draw as shape_slider, in [0, 100].
    shape_slider: Int,
    // The speed slider's playback rate: 1.0 is normal speed.
    speed: Float,
    // Whether the pause button is engaged. While True the canvas rate is 0.0,
    // but `speed` is kept so resuming restores the slider's rate.
    paused: Bool,
    // Whether the animation has reached the end of its last path. Reported by
    // the canvas (see render.on_finished_change); the pause button becomes a
    // replay button while this is True.
    finished: Bool,
    // Name shown as selected in the drawing drop-down.
    selected_drawing: String,
    // Named drawings (name, source), kept in sync with localStorage.
    drawings: List(#(String, String)),
    // Line stroke pattern from the pattern drop-down (left of templates).
    line_pattern: LinePattern,
    // Animal cursor that follows each line tip (extension #2).
    cursor: DrawCursor,
    // Trail particles behind the stroke tip (extension #3).
    trail: TrailEffect,
    // Page / editor color scheme (extension #5).
    theme: EditorTheme,
    // Soft looping background music (extension #10). On by default.
    bgm_on: Bool,
    // Cursor step / cheer sound effects (extension #10). On by default.
    sfx_on: Bool,
    // World-unit grid and axes on the canvas (extension #11). Off by default.
    guides_on: Bool,
    // Tick-mark unit labels on the grid (extension #11). Off by default.
    guide_labels_on: Bool,
    // Hover coordinate tooltip on the canvas (extension #11). Off by default.
    hover_coords_on: Bool,
    // Width of the code column in CSS pixels (extension #9).
    editor_width_px: Int,
    // True while the user is dragging the editor resize handle.
    resizing_editor: Bool,
  )
}

pub type Msg {
  // Programmatic code load (init / drawing switch).
  SetCode(String)
  // Keystroke from the editor mounted for a specific drawing name; ignored if
  // that name is no longer selected (avoids stale updates after a switch).
  EditorInput(String, String)
  SetShapeSlider(Int)
  SetSpeed(Float)
  TogglePause
  SetFinished(Bool)
  Replay
  SelectDrawing(String)
  SetLinePattern(LinePattern)
  SetCursor(DrawCursor)
  SetTrail(TrailEffect)
  SetTheme(EditorTheme)
  ToggleBgm
  ToggleSfx
  SetGuides(Bool)
  SetGuideLabels(Bool)
  SetHoverCoords(Bool)
  StartEditorResize
  EditorResizeTo(Int)
  EndEditorResize

  // Layout controls
  ToggleCode
}

fn editor_input(drawing_name: String) -> fn(String) -> Msg {
  fn(text) { EditorInput(drawing_name, text) }
}

const default_shape_slider = 10

const default_speed = 1.0

const default_editor_width_px = 520

const min_editor_width_px = 280

const max_editor_width_px = 900

const library_key = "animator-drawings"

const selected_key = "animator-selected"

const theme_key = "animator-theme"

const bgm_key = "animator-bgm"

const sfx_key = "animator-sfx"

const guides_key = "animator-guides"

const guide_labels_key = "animator-guide-labels"

const hover_coords_key = "animator-hover-coords"

// Window pointermove/up while dragging the code-column resize handle.
@external(javascript, "./resize_ffi.mjs", "startEditorResize")
fn do_start_editor_resize(on_move: fn(Int) -> Nil, on_up: fn() -> Nil) -> Nil

fn start_editor_resize_effect() -> Effect(Msg) {
  effect.from(fn(dispatch) {
    do_start_editor_resize(fn(x) { dispatch(EditorResizeTo(x)) }, fn() {
      dispatch(EndEditorResize)
    })
  })
}

fn clamp_editor_width(px: Int) -> Int {
  int.max(min_editor_width_px, int.min(px, max_editor_width_px))
}

// Default starter code plus the named templates from examples.gleam.
fn default_library() -> List(#(String, String)) {
  [#(default_drawing, default_code), ..examples.all]
}

fn encode_library(drawings: List(#(String, String))) -> String {
  json.array(drawings, fn(entry) {
    let #(name, source) = entry
    json.preprocessed_array([json.string(name), json.string(source)])
  })
  |> json.to_string
}

fn decode_library(raw: String) -> Result(List(#(String, String)), Nil) {
  let decoder = {
    use pairs <- decode.then(decode.list(decode.list(decode.string)))
    decode.success(
      list.filter_map(pairs, fn(pair) {
        case pair {
          [name, source] -> Ok(#(name, source))
          _ -> Error(Nil)
        }
      }),
    )
  }
  case json.parse(from: raw, using: decoder) {
    Ok([]) -> Error(Nil)
    Ok(drawings) -> Ok(drawings)
    Error(_) -> Error(Nil)
  }
}

fn save_library(drawings: List(#(String, String))) -> Nil {
  data.storage_set(library_key, encode_library(drawings))
}

fn save_selected(name: String) -> Nil {
  data.storage_set(selected_key, name)
}

fn load_library() -> List(#(String, String)) {
  case data.storage_get(library_key) {
    Ok(raw) ->
      case decode_library(raw) {
        Ok(drawings) -> drawings
        Error(Nil) -> {
          let drawings = default_library()
          save_library(drawings)
          drawings
        }
      }
    Error(Nil) -> {
      let drawings = default_library()
      save_library(drawings)
      drawings
    }
  }
}

fn source_for_drawing(
  drawings: List(#(String, String)),
  name: String,
) -> Result(String, Nil) {
  list.find_map(drawings, fn(entry) {
    let #(n, source) = entry
    case n == name {
      True -> Ok(source)
      False -> Error(Nil)
    }
  })
}

fn save_theme(theme: EditorTheme) -> Nil {
  data.storage_set(theme_key, theme_to_string(theme))
}

fn load_theme() -> EditorTheme {
  case data.storage_get(theme_key) {
    Ok(s) -> theme_from_string(s)
    Error(Nil) -> ThemeDefault
  }
}

fn bool_to_storage(on: Bool) -> String {
  case on {
    True -> "on"
    False -> "off"
  }
}

fn bool_from_storage(s: String, default: Bool) -> Bool {
  case s {
    "on" -> True
    "off" -> False
    _ -> default
  }
}

fn save_bgm(on: Bool) -> Nil {
  data.storage_set(bgm_key, bool_to_storage(on))
}

fn save_sfx(on: Bool) -> Nil {
  data.storage_set(sfx_key, bool_to_storage(on))
}

fn save_guides(on: Bool) -> Nil {
  data.storage_set(guides_key, bool_to_storage(on))
}

fn save_guide_labels(on: Bool) -> Nil {
  data.storage_set(guide_labels_key, bool_to_storage(on))
}

fn save_hover_coords(on: Bool) -> Nil {
  data.storage_set(hover_coords_key, bool_to_storage(on))
}

/// Defaults to True (both sounds on) when nothing is stored yet.
fn load_bgm() -> Bool {
  case data.storage_get(bgm_key) {
    Ok(s) -> bool_from_storage(s, True)
    Error(Nil) -> True
  }
}

fn load_sfx() -> Bool {
  case data.storage_get(sfx_key) {
    Ok(s) -> bool_from_storage(s, True)
    Error(Nil) -> True
  }
}

/// Defaults to False so finished drawings stay uncluttered until opted in.
fn load_guides() -> Bool {
  case data.storage_get(guides_key) {
    Ok(s) -> bool_from_storage(s, False)
    Error(Nil) -> False
  }
}

fn load_guide_labels() -> Bool {
  case data.storage_get(guide_labels_key) {
    Ok(s) -> bool_from_storage(s, False)
    Error(Nil) -> False
  }
}

fn load_hover_coords() -> Bool {
  case data.storage_get(hover_coords_key) {
    Ok(s) -> bool_from_storage(s, False)
    Error(Nil) -> False
  }
}

fn load_selected(drawings: List(#(String, String))) -> String {
  let fallback = case drawings {
    [#(name, _), ..] -> name
    [] -> default_drawing
  }
  case data.storage_get(selected_key) {
    Ok(name) ->
      case source_for_drawing(drawings, name) {
        Ok(_) -> name
        Error(Nil) -> fallback
      }
    Error(Nil) -> fallback
  }
}

fn update_drawing_source(
  drawings: List(#(String, String)),
  name: String,
  source: String,
) -> List(#(String, String)) {
  case list.any(drawings, fn(entry) { entry.0 == name }) {
    True ->
      list.map(drawings, fn(entry) {
        let #(n, _) = entry
        case n == name {
          True -> #(n, source)
          False -> entry
        }
      })
    False -> list.append(drawings, [#(name, source)])
  }
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let drawings = load_library()
  let selected = load_selected(drawings)
  let theme = load_theme()
  let bgm_on = load_bgm()
  let sfx_on = load_sfx()
  let guides_on = load_guides()
  let guide_labels_on = load_guide_labels()
  let hover_coords_on = load_hover_coords()
  let source = case source_for_drawing(drawings, selected) {
    Ok(s) -> s
    Error(Nil) -> default_code
  }
  #(
    Model(
      source: source,
      code_open: True,
      output: "",
      shape_slider: default_shape_slider,
      speed: default_speed,
      paused: False,
      finished: False,
      selected_drawing: selected,
      drawings: drawings,
      line_pattern: Regular,
      cursor: NoCursor,
      trail: NoTrail,
      theme: theme,
      bgm_on: bgm_on,
      sfx_on: sfx_on,
      guides_on: guides_on,
      guide_labels_on: guide_labels_on,
      hover_coords_on: hover_coords_on,
      editor_width_px: default_editor_width_px,
      resizing_editor: False,
    ),
    // Effects that happen automatically at the start go here.
    effect.batch([
      // Registered first so the canvas can report finishing from the start.
      effect.from(fn(dispatch) {
        render.on_finished_change(fn(finished) {
          dispatch(SetFinished(finished))
        })
      }),
      effect.from(fn(_) {
        render.set_line_pattern(pattern_to_string(Regular))
        render.set_cursor(cursor_to_string(NoCursor))
        render.set_trail(trail_to_string(NoTrail))
        // Preferences only — BGM still needs a user gesture to actually play.
        render.set_sfx_enabled(sfx_on)
        render.set_bgm_enabled(bgm_on)
        render.set_guides_enabled(guides_on)
        render.set_guide_labels_enabled(guide_labels_on)
        render.set_hover_coords_enabled(hover_coords_on)
      }),
      editor.mount(source, editor_input(selected)),
      effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
    ]),
  )
}

fn pattern_to_string(pattern: LinePattern) -> String {
  case pattern {
    Regular -> "regular"
    Dotted -> "dotted"
    Dashed -> "dashed"
  }
}

fn pattern_from_string(s: String) -> LinePattern {
  case s {
    "dotted" -> Dotted
    "dashed" -> Dashed
    _ -> Regular
  }
}

fn cursor_to_string(cursor: DrawCursor) -> String {
  case cursor {
    NoCursor -> "none"
    Cat -> "cat"
    Dog -> "dog"
    Bug -> "bug"
  }
}

fn cursor_from_string(s: String) -> DrawCursor {
  case s {
    "cat" -> Cat
    "dog" -> Dog
    "bug" -> Bug
    _ -> NoCursor
  }
}

fn trail_to_string(trail: TrailEffect) -> String {
  case trail {
    NoTrail -> "none"
    TrailCircles -> "circles"
    TrailTriangles -> "triangles"
    TrailSquares -> "squares"
  }
}

fn trail_from_string(s: String) -> TrailEffect {
  case s {
    "circles" -> TrailCircles
    "triangles" -> TrailTriangles
    "squares" -> TrailSquares
    _ -> NoTrail
  }
}

fn theme_to_string(theme: EditorTheme) -> String {
  case theme {
    ThemeDefault -> "default"
    ThemeAyu -> "ayu"
    ThemeMonokaiPro -> "monokai-pro"
    ThemeTokyoNight -> "tokyo-night"
    ThemeSynthwave84 -> "synthwave-84"
    ThemeNightOwl -> "night-owl"
    ThemeCobalt2 -> "cobalt2"
    ThemeNoctis -> "noctis"
    ThemePinkCatBoo -> "pink-cat-boo"
    ThemeNebula -> "nebula"
  }
}

fn theme_from_string(s: String) -> EditorTheme {
  case s {
    "ayu" -> ThemeAyu
    "monokai-pro" -> ThemeMonokaiPro
    "tokyo-night" -> ThemeTokyoNight
    "synthwave-84" -> ThemeSynthwave84
    "night-owl" -> ThemeNightOwl
    "cobalt2" -> ThemeCobalt2
    "noctis" -> ThemeNoctis
    "pink-cat-boo" -> ThemePinkCatBoo
    "nebula" -> ThemeNebula
    _ -> ThemeDefault
  }
}

fn theme_class(theme: EditorTheme) -> String {
  case theme {
    ThemeDefault -> ""
    ThemeAyu -> " theme-ayu"
    ThemeMonokaiPro -> " theme-monokai-pro"
    ThemeTokyoNight -> " theme-tokyo-night"
    ThemeSynthwave84 -> " theme-synthwave-84"
    ThemeNightOwl -> " theme-night-owl"
    ThemeCobalt2 -> " theme-cobalt2"
    ThemeNoctis -> " theme-noctis"
    ThemePinkCatBoo -> " theme-pink-cat-boo"
    ThemeNebula -> " theme-nebula"
  }
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

/// Convert Paths to RenderPaths and push them to the page canvas.
/// When reset is True, the reveal restarts from time 0 (used on code edits).
/// When False, the clock is kept so a finished drawing stays complete while
/// the shape slider morphs the geometry.
fn push_drawing(
  paths: List(Path),
  speed: Float,
  pattern: LinePattern,
  cursor: DrawCursor,
  trail: TrailEffect,
  reset: Bool,
) -> Effect(Msg) {
  effect.from(fn(_) {
    let strokes = list.map(paths, render.render_path)
    render.set_line_pattern(pattern_to_string(pattern))
    render.set_cursor(cursor_to_string(cursor))
    render.set_trail(trail_to_string(trail))
    render.set_speed(speed)
    render.set_drawing(strokes)
    case reset {
      True -> render.reset_clock()
      False -> Nil
    }
  })
}

fn apply_drawing(
  model: Model,
  source: String,
  shape_slider: Int,
  reset: Bool,
) -> #(Model, Effect(Msg)) {
  case run_source(shape_slider, source) {
    Ok(paths) -> #(
      Model(..model, output: "", source: source, shape_slider: shape_slider),
      push_drawing(
        paths,
        effective_rate(model),
        model.line_pattern,
        model.cursor,
        model.trail,
        reset,
      ),
    )
    Error(msg) -> #(
      Model(..model, output: msg, source: source, shape_slider: shape_slider),
      effect.none(),
    )
  }
}

// Update the stroke pattern and replay the current drawing from the start.
fn apply_line_pattern(
  model: Model,
  pattern: LinePattern,
) -> #(Model, Effect(Msg)) {
  let model = Model(..model, line_pattern: pattern)
  apply_drawing(model, model.source, model.shape_slider, True)
}

// Choose a drawing cursor (or none) and replay so actors restart cleanly.
fn apply_cursor(model: Model, cursor: DrawCursor) -> #(Model, Effect(Msg)) {
  let model = Model(..model, cursor: cursor)
  apply_drawing(model, model.source, model.shape_slider, True)
}

fn apply_trail(model: Model, trail: TrailEffect) -> #(Model, Effect(Msg)) {
  let model = Model(..model, trail: trail)
  apply_drawing(model, model.source, model.shape_slider, True)
}

/// The rate the canvas should actually run at: 0.0 while paused, otherwise the
/// speed slider's value.
fn effective_rate(model: Model) -> Float {
  case model.paused {
    True -> 0.0
    False -> model.speed
  }
}

fn set_canvas_speed(rate: Float) -> Effect(Msg) {
  effect.from(fn(_) { render.set_speed(rate) })
}

// Moving the speed slider while paused remembers the new speed but stays paused.
fn apply_speed(model: Model, speed: Float) -> #(Model, Effect(Msg)) {
  let model = Model(..model, speed: speed)
  #(model, set_canvas_speed(effective_rate(model)))
}

fn apply_pause(model: Model) -> #(Model, Effect(Msg)) {
  let model = Model(..model, paused: !model.paused)
  #(model, set_canvas_speed(effective_rate(model)))
}

// Play the finished animation again from the start. This also unpauses, and
// restores the default speed if the speed slider was at 0, since the replay
// wouldn't move otherwise. Negative speeds still move (backward), so keep them.
fn apply_replay(model: Model) -> #(Model, Effect(Msg)) {
  let speed = case model.speed == 0.0 {
    True -> default_speed
    False -> model.speed
  }
  let model = Model(..model, paused: False, speed: speed)
  #(
    model,
    effect.from(fn(_) {
      render.set_speed(effective_rate(model))
      render.reset_clock()
    }),
  )
}

// Replace the editor and animation with a named drawing from the library.
fn apply_select_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  case source_for_drawing(model.drawings, name) {
    Error(Nil) -> #(model, effect.none())
    Ok(source) -> {
      save_selected(name)
      let model = Model(..model, selected_drawing: name)
      let #(model, draw_effect) =
        apply_drawing(model, source, model.shape_slider, True)
      // Mount first (teardown must not emit edits — see editor_ffi), then
      // push+reset so the canvas always restarts for the new drawing.
      #(
        model,
        effect.batch([
          editor.mount(source, editor_input(name)),
          draw_effect,
        ]),
      )
    }
  }
}

// Persist the current editor text under the selected drawing name.
fn apply_set_code(model: Model, text: String) -> #(Model, Effect(Msg)) {
  let drawings =
    update_drawing_source(model.drawings, model.selected_drawing, text)
  save_library(drawings)
  apply_drawing(
    Model(..model, drawings: drawings),
    text,
    model.shape_slider,
    !model.paused,
  )
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, evaluate user code and animate (or
    // report errors). Broken code leaves the previous drawing on the canvas.
    // While paused the clock is kept, so the edited drawing shows at the same
    // moment instead of the canvas going blank. Edits are written back into
    // the library and localStorage under the selected drawing.
    SetCode(text) -> apply_set_code(model, text)

    EditorInput(name, text) ->
      case name == model.selected_drawing {
        True -> apply_set_code(model, text)
        False -> #(model, effect.none())
      }

    // Re-run draw at the new slider value; keep the clock so a finished
    // drawing updates in place instead of replaying from empty.
    SetShapeSlider(value) -> apply_drawing(model, model.source, value, False)

    // Only the playback rate changes; geometry and clock stay put.
    SetSpeed(speed) -> apply_speed(model, speed)

    // Pause or resume; the clock stays where it is.
    TogglePause -> apply_pause(model)

    // Reported by the canvas when the animation finishes or stops being finished.
    SetFinished(finished) -> #(
      Model(..model, finished: finished),
      effect.none(),
    )

    Replay -> apply_replay(model)

    SelectDrawing(name) -> apply_select_drawing(model, name)

    // Restart the animation with the new stroke dash pattern (solid/dot/dash).
    SetLinePattern(pattern) -> apply_line_pattern(model, pattern)

    SetCursor(cursor) -> apply_cursor(model, cursor)

    SetTrail(trail) -> apply_trail(model, trail)

    SetTheme(theme) -> {
      save_theme(theme)
      #(Model(..model, theme: theme), effect.none())
    }

    ToggleBgm -> {
      let on = !model.bgm_on
      save_bgm(on)
      #(
        Model(..model, bgm_on: on),
        effect.from(fn(_) { render.set_bgm_enabled(on) }),
      )
    }

    ToggleSfx -> {
      let on = !model.sfx_on
      save_sfx(on)
      #(
        Model(..model, sfx_on: on),
        effect.from(fn(_) { render.set_sfx_enabled(on) }),
      )
    }

    SetGuides(on) -> {
      save_guides(on)
      #(
        Model(..model, guides_on: on),
        effect.from(fn(_) { render.set_guides_enabled(on) }),
      )
    }

    SetGuideLabels(on) -> {
      save_guide_labels(on)
      #(
        Model(..model, guide_labels_on: on),
        effect.from(fn(_) { render.set_guide_labels_enabled(on) }),
      )
    }

    SetHoverCoords(on) -> {
      save_hover_coords(on)
      #(
        Model(..model, hover_coords_on: on),
        effect.from(fn(_) { render.set_hover_coords_enabled(on) }),
      )
    }

    StartEditorResize -> #(
      Model(..model, resizing_editor: True),
      start_editor_resize_effect(),
    )

    EditorResizeTo(px) -> #(
      Model(..model, editor_width_px: clamp_editor_width(px)),
      effect.none(),
    )

    EndEditorResize -> #(Model(..model, resizing_editor: False), effect.none())
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let base = case model.code_open, model.resizing_editor {
    False, _ -> "app code-hidden"
    True, True -> "app is-resizing-editor"
    True, False -> "app"
  }
  let app_class = base <> theme_class(model.theme)
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide. Width is set
  // in px so the flex canvas column fills whatever space remains.
  html.div([attr.class(app_class)], [
    html.div(
      [
        attr.class("code-col"),
        attr.styles([
          #("width", int.to_string(model.editor_width_px) <> "px"),
        ]),
      ],
      [
        editor.view_panel(ToggleCode, view_header_menus(model)),
        html.div(
          [
            attr.class("editor-resize-handle"),
            attr.attribute("title", "Drag to resize editor"),
            attr.attribute("role", "separator"),
            attr.attribute("aria-orientation", "vertical"),
            event.on("pointerdown", decode.success(StartEditorResize)),
          ],
          [],
        ),
      ],
    ),
    view_anim(model),
  ])
}

/// Template, line weight, particles, then cursor — each with a label above.
fn view_header_menus(model: Model) -> Element(Msg) {
  html.div([attr.class("header-menus")], [
    view_drawing_select(model),
    view_line_pattern_select(model),
    view_trail_select(model),
    view_cursor_select(model),
  ])
}

fn header_menu_group(label: String, select: Element(Msg)) -> Element(Msg) {
  html.label([attr.class("header-menu-group")], [
    html.span([attr.class("header-menu-label")], [html.text(label)]),
    select,
  ])
}

fn view_line_pattern_select(model: Model) -> Element(Msg) {
  header_menu_group(
    "Line Weight",
    html.select(
      [
        attr.class("drawing-select pattern-select"),
        attr.attribute("data-test-id", "line-pattern-select"),
        attr.attribute("title", "Line Weight"),
        event.on_input(fn(v) { SetLinePattern(pattern_from_string(v)) }),
      ],
      [
        pattern_option("regular", "Regular", model.line_pattern == Regular),
        pattern_option("dotted", "Dotted", model.line_pattern == Dotted),
        pattern_option("dashed", "Dashed", model.line_pattern == Dashed),
      ],
    ),
  )
}

fn pattern_option(
  value: String,
  label: String,
  selected: Bool,
) -> Element(Msg) {
  html.option([attr.value(value), attr.selected(selected)], label)
}

fn view_drawing_select(model: Model) -> Element(Msg) {
  header_menu_group(
    "Template",
    html.select(
      [
        attr.class("drawing-select"),
        attr.attribute("data-test-id", "drawing-select"),
        attr.attribute("title", "Template"),
        event.on_input(SelectDrawing),
      ],
      list.map(model.drawings, fn(entry) {
        let #(name, _) = entry
        html.option(
          [attr.value(name), attr.selected(name == model.selected_drawing)],
          name,
        )
      }),
    ),
  )
}

fn view_trail_select(model: Model) -> Element(Msg) {
  header_menu_group(
    "Particles",
    html.select(
      [
        attr.class("drawing-select trail-select"),
        attr.attribute("data-test-id", "trail-select"),
        attr.attribute("title", "Particles"),
        event.on_input(fn(v) { SetTrail(trail_from_string(v)) }),
      ],
      [
        trail_option("none", "None", model.trail == NoTrail),
        trail_option("circles", "Circles", model.trail == TrailCircles),
        trail_option("triangles", "Triangles", model.trail == TrailTriangles),
        trail_option("squares", "Squares", model.trail == TrailSquares),
      ],
    ),
  )
}

fn trail_option(value: String, label: String, selected: Bool) -> Element(Msg) {
  html.option([attr.value(value), attr.selected(selected)], label)
}

fn view_cursor_select(model: Model) -> Element(Msg) {
  header_menu_group(
    "Cursor",
    html.select(
      [
        attr.class("drawing-select cursor-select"),
        attr.attribute("data-test-id", "cursor-select"),
        attr.attribute("title", "Cursor"),
        event.on_input(fn(v) { SetCursor(cursor_from_string(v)) }),
      ],
      [
        cursor_option("none", "No cursor", model.cursor == NoCursor),
        cursor_option("cat", "Cat 🐱", model.cursor == Cat),
        cursor_option("dog", "Dog 🐶", model.cursor == Dog),
        cursor_option("bug", "Bug 🐛", model.cursor == Bug),
      ],
    ),
  )
}

fn cursor_option(value: String, label: String, selected: Bool) -> Element(Msg) {
  html.option([attr.value(value), attr.selected(selected)], label)
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    view_guides_menu(model),
    view_theme_select(model),
    html.canvas([attr.id("animation-canvas"), attr.class("canvas")]),
    view_controls(model),
    case model.output {
      "" -> element.none()
      msg -> html.pre([attr.class("output")], [html.text(msg)])
    },
  ])
}

/// Top-left canvas Guides menu: grid, optional unit labels, and hover coords.
/// Hover coordinates is independent of the grid toggle.
fn view_guides_menu(model: Model) -> Element(Msg) {
  let labels_toggle = case model.guides_on {
    False -> element.none()
    True ->
      html.label(
        [
          attr.class("guides-toggle"),
          attr.attribute("title", "Show unit numbers on tick marks"),
        ],
        [
          html.input([
            attr.type_("checkbox"),
            attr.class("guides-checkbox"),
            attr.attribute("data-test-id", "guide-labels-toggle"),
            attr.checked(model.guide_labels_on),
            event.on_check(SetGuideLabels),
          ]),
          html.span([attr.class("guides-caption")], [html.text("Show units")]),
        ],
      )
  }
  html.div([attr.class("guides-menu")], [
    html.div([attr.class("header-menu-group")], [
      html.span([attr.class("header-menu-label")], [html.text("Coordinates")]),
      html.div([attr.class("guides-toggles")], [
        html.label(
          [
            attr.class("guides-toggle"),
            attr.attribute("title", "Show grid and axes"),
          ],
          [
            html.input([
              attr.type_("checkbox"),
              attr.class("guides-checkbox"),
              attr.attribute("data-test-id", "guides-toggle"),
              attr.checked(model.guides_on),
              event.on_check(SetGuides),
            ]),
            html.span([attr.class("guides-caption")], [html.text("Show grid")]),
          ],
        ),
        labels_toggle,
        html.label(
          [
            attr.class("guides-toggle"),
            attr.attribute("title", "Show Point coordinates under the cursor"),
          ],
          [
            html.input([
              attr.type_("checkbox"),
              attr.class("guides-checkbox"),
              attr.attribute("data-test-id", "hover-coords-toggle"),
              attr.checked(model.hover_coords_on),
              event.on_check(SetHoverCoords),
            ]),
            html.span([attr.class("guides-caption")], [
              html.text("Hover coordinates"),
            ]),
          ],
        ),
      ]),
    ]),
  ])
}

fn view_theme_select(model: Model) -> Element(Msg) {
  html.div([attr.class("theme-menu")], [
    header_menu_group(
      "Theme",
      html.select(
        [
          attr.class("drawing-select theme-select"),
          attr.attribute("data-test-id", "theme-select"),
          attr.attribute("title", "Theme"),
          event.on_input(fn(v) { SetTheme(theme_from_string(v)) }),
        ],
        [
          theme_option("default", "Default", model.theme == ThemeDefault),
          theme_option("ayu", "Ayu", model.theme == ThemeAyu),
          theme_option(
            "monokai-pro",
            "Monokai Pro",
            model.theme == ThemeMonokaiPro,
          ),
          theme_option(
            "tokyo-night",
            "Tokyo Night",
            model.theme == ThemeTokyoNight,
          ),
          theme_option(
            "synthwave-84",
            "SynthWave '84",
            model.theme == ThemeSynthwave84,
          ),
          theme_option("night-owl", "Night Owl", model.theme == ThemeNightOwl),
          theme_option("cobalt2", "Cobalt2", model.theme == ThemeCobalt2),
          theme_option("noctis", "Noctis", model.theme == ThemeNoctis),
          theme_option(
            "pink-cat-boo",
            "Pink Cat Boo",
            model.theme == ThemePinkCatBoo,
          ),
          theme_option("nebula", "Nebula", model.theme == ThemeNebula),
        ],
      ),
    ),
    view_audio_toggles(model),
    view_sound_credits(),
  ])
}

/// Mute/unmute buttons under Theme: icon button left, label right.
fn view_audio_toggles(model: Model) -> Element(Msg) {
  html.div([attr.class("audio-toggles")], [
    view_audio_toggle("Music", "bgm-toggle", model.bgm_on, ToggleBgm),
    view_audio_toggle("SFX", "sfx-toggle", model.sfx_on, ToggleSfx),
  ])
}

/// Attribution for BGM / SFX (sources from sounds/README.md).
fn view_sound_credits() -> Element(Msg) {
  html.details([attr.class("sound-credits")], [
    html.summary([attr.class("sound-credits-summary")], [
      html.text("Sound Credits"),
    ]),
    html.ul([attr.class("sound-credits-list")], [
      sound_credit(
        "BGM",
        "A cup of tea.mp3",
        "https://opengameart.org/content/lofi-compilation",
      ),
      sound_credit(
        "Cat SFX",
        "mmaaAAAaah (YouTube)",
        "https://www.youtube.com/watch?v=SWkMYO9V_-k",
      ),
      sound_credit(
        "Dog SFX",
        "Single Bark Sound Effect (YouTube)",
        "https://www.youtube.com/watch?v=U7IlnQdcTqY",
      ),
      sound_credit(
        "Bug SFX",
        "YIPPEE (YouTube)",
        "https://www.youtube.com/watch?v=d1NjkYjRn34",
      ),
      sound_credit(
        "Cartoon Running Sounds (YouTube)",
        "running",
        "https://www.youtube.com/watch?v=Ag4UPT7Zd8E",
      ),
    ]),
  ])
}

fn sound_credit(label: String, title: String, url: String) -> Element(Msg) {
  html.li([attr.class("sound-credit")], [
    html.span([attr.class("sound-credit-label")], [html.text(label <> " — ")]),
    html.a(
      [
        attr.href(url),
        attr.target("_blank"),
        attr.rel("noopener noreferrer"),
        attr.class("sound-credit-link"),
      ],
      [html.text(title)],
    ),
  ])
}

fn view_audio_toggle(
  label: String,
  test_id: String,
  on: Bool,
  msg: Msg,
) -> Element(Msg) {
  let title = case on {
    True -> "Mute " <> label
    False -> "Unmute " <> label
  }
  let btn_class = case on {
    True -> "audio-toggle-btn is-on"
    False -> "audio-toggle-btn is-off"
  }
  html.div([attr.class("audio-toggle-row")], [
    html.button(
      [
        attr.class(btn_class),
        attr.attribute("type", "button"),
        attr.attribute("data-test-id", test_id),
        attr.attribute("title", title),
        attr.attribute("aria-label", title),
        attr.attribute("aria-pressed", case on {
          True -> "true"
          False -> "false"
        }),
        event.on_click(msg),
      ],
      [audio_icon(on)],
    ),
    html.span([attr.class("audio-toggle-label")], [html.text(label)]),
  ])
}

/// Speaker SVGs use currentColor so they follow the active UI theme.
fn audio_icon(on: Bool) -> Element(Msg) {
  let svg = case on {
    True ->
      "<svg class=\"audio-icon\" viewBox=\"0 0 24 24\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z\"/></svg>"
    False ->
      "<svg class=\"audio-icon\" viewBox=\"0 0 24 24\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M16.5 12c0-1.77-1.02-3.29-2.5-4.03v2.21l2.45 2.45c.03-.2.05-.41.05-.63zm2.5 0c0 .94-.2 1.82-.54 2.64l1.51 1.51C20.63 14.91 21 13.5 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71zM4.27 3L3 4.27 7.73 9H3v6h4l5 5v-6.73l4.25 4.25c-.67.52-1.42.93-2.25 1.18v2.06c1.38-.31 2.63-.95 3.69-1.81L19.73 21 21 19.73l-9-9L4.27 3zM12 4L9.91 6.09 12 8.18V4z\"/></svg>"
  }
  element.unsafe_raw_html("", "span", [attr.class("audio-icon-wrap")], svg)
}

fn theme_option(value: String, label: String, selected: Bool) -> Element(Msg) {
  html.option([attr.value(value), attr.selected(selected)], label)
}

fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-controls")], [
    view_pause_button(model),
    view_shape_slider(model),
    view_speed_slider(model),
  ])
}

fn view_shape_slider(model: Model) -> Element(Msg) {
  html.label([attr.class("control")], [
    html.span([attr.class("control-label")], [html.text("shape")]),
    html.input([
      attr.type_("range"),
      attr.min("0"),
      attr.max("100"),
      attr.value(int.to_string(model.shape_slider)),
      attr.attribute("data-test-id", "shape-slider"),
      event.on_input(fn(v) {
        SetShapeSlider(result.unwrap(int.parse(v), model.shape_slider))
      }),
    ]),
    html.span([attr.class("control-value")], [
      html.text(int.to_string(model.shape_slider)),
    ]),
  ])
}

/// Speed UI is 0..300 in steps of 100 → whole rates -1, 0, 1, 2.
/// Slider 0 is reverse (-1); 200 is normal (1); 300 is 2×.
fn view_speed_slider(model: Model) -> Element(Msg) {
  let rate = float.round(model.speed)
  let position = { rate + 1 } * 100
  html.label([attr.class("control")], [
    html.span([attr.class("control-label")], [html.text("speed")]),
    html.input([
      attr.type_("range"),
      attr.min("0"),
      attr.max("300"),
      attr.step("100"),
      attr.value(int.to_string(position)),
      attr.attribute("data-test-id", "speed-slider"),
      event.on_input(fn(v) {
        SetSpeed(case int.parse(v) {
          Ok(n) -> int.to_float(n / 100 - 1)
          Error(_) -> model.speed
        })
      }),
    ]),
    html.span([attr.class("control-value")], [
      html.text(int.to_string(rate)),
    ]),
  ])
}

// Play/pause toggle shown above the sliders. It shows the action a click will
// perform: ⏸ while playing, ▶ while paused, and ↻ (replay) once the animation
// has finished.
fn view_pause_button(model: Model) -> Element(Msg) {
  let #(icon, label, msg) = case model.finished, model.paused {
    True, _ -> #("↻", "Replay", Replay)
    False, True -> #("▶", "Play", TogglePause)
    False, False -> #("⏸", "Pause", TogglePause)
  }
  html.button(
    [
      attr.class("icon-btn pause-button"),
      attr.attribute("title", label),
      attr.attribute("aria-label", label),
      attr.attribute("data-test-id", "pause-button"),
      event.on_click(msg),
    ],
    [html.text(icon)],
  )
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
