//// Drawing a program: call its draw function on the shape slider's value and
//// convert the list it returns into the Paths the animator renders.
////
//// The user's integers become the Float fields the geometry needs.

import errors.{type EvalError, BadDrawing, PathLimit}
import evaluator.{type GlobalFrame, type Value, VData, VInt, VList, VString}
import gleam/int
import gleam/list
import gleam/result
import limits
import shape.{
  type Path, type Point, type Shape, Circle, ColorLine, Ellipse, Line, Path,
  Point, Quad, Rectangle, Square, Triangle,
}

/// Call the program's draw function on shape_slider, returning its list of
/// paths or the evaluation error, so the app can show failures.
pub fn try_draw(
  shape_slider: Int,
  global: GlobalFrame,
) -> Result(List(Path), EvalError) {
  case evaluator.run("draw", [VInt(shape_slider)], global) {
    Ok(VList(items)) ->
      // The step allowance bounds what evaluation can build, but the
      // renderer redraws every path each frame, so a finished drawing is
      // also capped.
      case list.length(items) > limits.path_limit {
        True -> Error(PathLimit)
        False -> list.try_map(items, to_path)
      }
    Ok(_) -> Error(BadDrawing("return value of draw is not a list"))
    Error(err) -> Error(err)
  }
}

fn to_path(v: Value) -> Result(Path, EvalError) {
  case v {
    VData("Path", [shape, VInt(start), VInt(end), VInt(thickness)]) -> {
      use s <- result.try(to_shape(shape))
      Ok(Path(
        s,
        int.to_float(start),
        int.to_float(end),
        int.to_float(thickness),
      ))
    }
    _ -> Error(BadDrawing("some element is not a well-formed path"))
  }
}

fn to_shape(v: Value) -> Result(Shape, EvalError) {
  case v {
    VData("Line", [start, end]) -> {
      use a <- result.try(to_point(start))
      use b <- result.try(to_point(end))
      Ok(Line(a, b))
    }
    VData("Quad", [start, control, end, VString(color)]) -> {
      use a <- result.try(to_point(start))
      use c <- result.try(to_point(control))
      use b <- result.try(to_point(end))
      Ok(Quad(a, c, b, color))
    }
    VData("Quad", [_, _, _, _]) ->
      Error(BadDrawing(
        "Quad needs Point start, Point control, Point end, and a string color",
      ))
    VData("ColorLine", [start, end, VString(color)]) -> {
      use a <- result.try(to_point(start))
      use b <- result.try(to_point(end))
      Ok(ColorLine(a, b, color))
    }
    VData("ColorLine", [_, _, _]) ->
      Error(BadDrawing("ColorLine color must be a string, like \"red\" or \"#89ddff\""))
    VData("Circle", [center, VInt(radius), VString(color)]) -> {
      use c <- result.try(to_point(center))
      Ok(Circle(c, int.to_float(radius), color))
    }
    VData("Circle", [_, _, _]) ->
      Error(BadDrawing(
        "Circle needs Point center, Int radius, and a string color",
      ))
    VData("Ellipse", [center, VInt(major), VInt(minor), VString(color)]) -> {
      use c <- result.try(to_point(center))
      Ok(Ellipse(c, int.to_float(major), int.to_float(minor), color))
    }
    VData("Ellipse", [_, _, _, _]) ->
      Error(BadDrawing(
        "Ellipse needs Point center, Int major_axis, Int minor_axis, and a string color",
      ))
    VData("Triangle", [center, VInt(circumradius), VString(color)]) -> {
      use c <- result.try(to_point(center))
      Ok(Triangle(c, int.to_float(circumradius), color))
    }
    VData("Triangle", [_, _, _]) ->
      Error(BadDrawing(
        "Triangle needs Point center, Int circumradius, and a string color",
      ))
    VData("Square", [center, VInt(radius), VString(color)]) -> {
      use c <- result.try(to_point(center))
      Ok(Square(c, int.to_float(radius), color))
    }
    VData("Square", [_, _, _]) ->
      Error(BadDrawing(
        "Square needs Point center, Int radius (half-diagonal), and a string color",
      ))
    VData("Rectangle", [center, VInt(length), VInt(width), VString(color)]) -> {
      use c <- result.try(to_point(center))
      Ok(Rectangle(c, int.to_float(length), int.to_float(width), color))
    }
    VData("Rectangle", [_, _, _, _]) ->
      Error(BadDrawing(
        "Rectangle needs Point center, Int length, Int width, and a string color",
      ))
    _ -> Error(BadDrawing("a Path's shape must be a recognized shape"))
  }
}

fn to_point(v: Value) -> Result(Point, EvalError) {
  case v {
    VData("Point", [VInt(x), VInt(y)]) ->
      Ok(Point(int.to_float(x), int.to_float(y)))
    _ -> Error(BadDrawing("expected a Point"))
  }
}
