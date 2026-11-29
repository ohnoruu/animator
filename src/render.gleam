//// Convert each shape into a list of points called a RenderPath.

import gleam/int
import gleam/list
import shape.{
  type Path, type Point, type Shape, Circle, ColorLine, Ellipse, Line, Point,
  Quad, Rectangle, Square, Triangle,
}

/// One path as canvas.mjs setDrawing consumes it (field by field): the
/// polyline, stroke colour/width, and the start and end times (in tenths of a second)
/// between which the reveal runs — so the renderer's clock needs no shape
/// knowledge.
pub type RenderPath {
  RenderPath(
    points: List(Point),
    thickness: Float,
    color: String,
    start: Float,
    end: Float,
  )
}

@external(javascript, "./math_ffi.mjs", "cos")
fn cos(x: Float) -> Float

@external(javascript, "./math_ffi.mjs", "sin")
fn sin(x: Float) -> Float

// ── The canvas (canvas.mjs) ───────────────────────────────────────────────────

/// Replace the drawing being animated in the page's
/// `<canvas id="animation-canvas">` element. If that element doesn't appear within
/// about 10 seconds, this logs an error to the browser console. This keeps the
/// current time, so a drawing that replaces a finished one appears complete. To
/// animate it from the start, also call reset_clock.
@external(javascript, "./canvas.mjs", "setDrawing")
pub fn set_drawing(paths: List(RenderPath)) -> Nil

/// Set the animation's speed, as a multiple of its normal speed: 1.0 is normal and
/// is where it starts, 0.0 pauses, and a negative rate plays it backward.
/// Time stops at the start of the drawing and when its last path finishes, so
/// playing a finished drawing again takes a call to reset_clock.
@external(javascript, "./canvas.mjs", "setSpeed")
pub fn set_speed(rate: Float) -> Nil

/// Set the stroke dash pattern used when painting polylines: "regular",
/// "dotted", or "dashed". Geometry from draw is unchanged; only stroking is.
@external(javascript, "./canvas.mjs", "setLinePattern")
pub fn set_line_pattern(pattern: String) -> Nil

/// Set the drawing cursor: "none", "cat", "dog", or "bug". An emoji follows
/// each path tip, then jumps off when that path finishes.
@external(javascript, "./canvas.mjs", "setCursor")
pub fn set_cursor(kind: String) -> Nil

/// Set the trail particle effect: "none", "circles", "triangles", or "squares".
/// Particles spawn at the stroke tip and fade out; colour matches the path.
@external(javascript, "./canvas.mjs", "setTrail")
pub fn set_trail(kind: String) -> Nil

/// Enable or disable looping background music (extension #10).
@external(javascript, "./canvas.mjs", "setBgmEnabled")
pub fn set_bgm_enabled(on: Bool) -> Nil

/// Enable or disable cursor sound effects (extension #10).
@external(javascript, "./canvas.mjs", "setSfxEnabled")
pub fn set_sfx_enabled(on: Bool) -> Nil

/// Show or hide the world-unit grid and axes on the canvas (extension #11).
@external(javascript, "./canvas.mjs", "setGuidesEnabled")
pub fn set_guides_enabled(on: Bool) -> Nil

/// Show or hide numeric labels on guide tick marks (extension #11).
@external(javascript, "./canvas.mjs", "setGuideLabelsEnabled")
pub fn set_guide_labels_enabled(on: Bool) -> Nil

/// Show or hide the hover coordinate tooltip on the canvas (extension #11).
@external(javascript, "./canvas.mjs", "setHoverCoordsEnabled")
pub fn set_hover_coords_enabled(on: Bool) -> Nil

/// Jump the animation back to its start, where the canvas is empty.
@external(javascript, "./canvas.mjs", "resetClock")
pub fn reset_clock() -> Nil

/// Register a callback that the canvas calls with True when the animation
/// finishes (time reaches the end of the last path) and with False when it stops
/// being finished (after reset_clock, or when the drawing becomes longer).
@external(javascript, "./canvas.mjs", "setOnFinishedChange")
pub fn on_finished_change(callback: fn(Bool) -> Nil) -> Nil

/// How many segments to use when flattening a Quad into a polyline.
const quad_segments = 24

/// Samples around a full turn for Circle / Ellipse (closed polylines).
const ellipse_segments = 48

/// 2π — Gleam's stdlib has no trig constants.
const tau = 6.283185307179586

/// √2, used to turn a square's half-diagonal into half-side length.
const sqrt2 = 1.4142135623730951

pub fn render_path(path: Path) -> RenderPath {
  let points = case path.shape {
    Line(a, b) -> [a, b]
    ColorLine(a, b, _) -> [a, b]
    Quad(a, c, b, _) -> sample_quad(a, c, b, quad_segments)
    Circle(c, r, _) -> sample_ellipse(c, r, r, ellipse_segments)
    Ellipse(c, major, minor, _) ->
      sample_ellipse(c, major, minor, ellipse_segments)
    Triangle(c, r, _) -> sample_triangle(c, r)
    Square(c, r, _) -> sample_square(c, r)
    Rectangle(c, length, width, _) -> sample_rectangle(c, length, width)
  }
  RenderPath(
    points,
    path.thickness,
    stroke_color(path.shape),
    path.start,
    path.end,
  )
}

/// Stroke colour lives on coloured shapes; Line defaults to white.
fn stroke_color(shape: Shape) -> String {
  case shape {
    ColorLine(_, _, color) -> color
    Quad(_, _, _, color) -> color
    Circle(_, _, color) -> color
    Ellipse(_, _, _, color) -> color
    Triangle(_, _, color) -> color
    Square(_, _, color) -> color
    Rectangle(_, _, _, color) -> color
    Line(_, _) -> "white"
  }
}

/// Sample a quadratic Bézier at t = 0, 1/n, ..., 1.
fn sample_quad(a: Point, c: Point, b: Point, n: Int) -> List(Point) {
  sample_quad_loop(a, c, b, n, 0, [])
}

fn sample_quad_loop(
  a: Point,
  c: Point,
  b: Point,
  n: Int,
  i: Int,
  acc: List(Point),
) -> List(Point) {
  case i > n {
    True -> list.reverse(acc)
    False -> {
      let t = int.to_float(i) /. int.to_float(n)
      sample_quad_loop(a, c, b, n, i + 1, [quad_at(a, c, b, t), ..acc])
    }
  }
}

/// Point on the quadratic Bézier: (1-t)²A + 2(1-t)tC + t²B.
fn quad_at(a: Point, c: Point, b: Point, t: Float) -> Point {
  let u = 1.0 -. t
  let uu = u *. u
  let tt = t *. t
  let ut2 = 2.0 *. u *. t
  Point(
    uu *. a.x +. ut2 *. c.x +. tt *. b.x,
    uu *. a.y +. ut2 *. c.y +. tt *. b.y,
  )
}

/// Sample an axis-aligned ellipse (circle when major == minor) at
/// θ = 0, 2π/n, ..., 2π so the polyline closes on the start point.
fn sample_ellipse(
  center: Point,
  major: Float,
  minor: Float,
  n: Int,
) -> List(Point) {
  sample_ellipse_loop(center, major, minor, n, 0, [])
}

fn sample_ellipse_loop(
  center: Point,
  major: Float,
  minor: Float,
  n: Int,
  i: Int,
  acc: List(Point),
) -> List(Point) {
  case i > n {
    True -> list.reverse(acc)
    False -> {
      let theta = tau *. int.to_float(i) /. int.to_float(n)
      let p =
        Point(
          center.x +. major *. cos(theta),
          center.y +. minor *. sin(theta),
        )
      sample_ellipse_loop(center, major, minor, n, i + 1, [p, ..acc])
    }
  }
}

/// Equilateral triangle: three vertices on the circumcircle, point-up, then close.
fn sample_triangle(center: Point, circumradius: Float) -> List(Point) {
  // Angles: -π/2, -π/2 + 2π/3, -π/2 + 4π/3.
  let a0 = triangle_vertex(center, circumradius, 0)
  let a1 = triangle_vertex(center, circumradius, 1)
  let a2 = triangle_vertex(center, circumradius, 2)
  [a0, a1, a2, a0]
}

fn triangle_vertex(center: Point, r: Float, i: Int) -> Point {
  let theta = -0.25 *. tau +. int.to_float(i) *. tau /. 3.0
  Point(center.x +. r *. cos(theta), center.y +. r *. sin(theta))
}

/// Axis-aligned square. `radius` is the half-diagonal, so half-side = r/√2.
fn sample_square(center: Point, radius: Float) -> List(Point) {
  let half = radius /. sqrt2
  sample_rectangle(center, half *. 2.0, half *. 2.0)
}

/// Axis-aligned rectangle: `length` = full x size, `width` = full y size.
fn sample_rectangle(center: Point, length: Float, width: Float) -> List(Point) {
  let hx = length /. 2.0
  let hy = width /. 2.0
  let a = Point(center.x -. hx, center.y -. hy)
  let b = Point(center.x +. hx, center.y -. hy)
  let c = Point(center.x +. hx, center.y +. hy)
  let d = Point(center.x -. hx, center.y +. hy)
  [a, b, c, d, a]
}
