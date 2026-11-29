//// The drawing Path types produced by the evaluator and rendered by the
//// animator.
////
//// The canvas maps a 1000-wide box centred on the origin onto its full size, and
//// x, y, and thickness are all in those units.

/// A point in world coordinates.
pub type Point {
  Point(x: Float, y: Float)
}

pub type Shape {
  Line(start: Point, end: Point)

  // Extended Shapes
  /// Quadratic Bézier: curve from start to end, pulled toward control.
  /// Colour is optional at construction time and defaults to white.
  Quad(start: Point, control: Point, end: Point, color: String)
  /// Straight line like Line, with its own CSS colour string.
  ColorLine(start: Point, end: Point, color: String)
  /// Circle centred at `center` with the given radius (extension #6).
  Circle(center: Point, radius: Float, color: String)
  /// Axis-aligned ellipse: semi-major / semi-minor axes (extension #6).
  Ellipse(center: Point, major: Float, minor: Float, color: String)
  /// Equilateral triangle; `circumradius` is the centre-to-vertex distance.
  Triangle(center: Point, circumradius: Float, color: String)
  /// Axis-aligned square; `radius` is the half-diagonal (centre-to-corner).
  Square(center: Point, radius: Float, color: String)
  /// Axis-aligned rectangle; `length` is full width (x), `width` full height (y).
  Rectangle(center: Point, length: Float, width: Float, color: String)
}

pub type Path {
  // start and end are the times (in tenths of a second) between which the path is
  // drawn: the reveal runs linearly from nothing at start to the complete shape at
  // end. A path with end <= start appears complete the moment it starts.
  // Stroke colour comes from coloured shapes or defaults to white in render.gleam —
  // Path itself has no colour field.
  Path(shape: Shape, start: Float, end: Float, thickness: Float)
}
