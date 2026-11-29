// Window-level pointer tracking for the code-column resize handle.
// Started from Gleam on pointerdown; cleaned up on pointerup.

let stop = null;

export function startEditorResize(onMove, onUp) {
  if (stop) stop();

  const move = (event) => {
    // clientX is the pointer's distance from the viewport's left edge, which
    // matches the editor column's width while the column is flush left.
    onMove(Math.round(event.clientX));
  };

  const up = () => {
    if (stop) stop();
    stop = null;
    onUp();
  };

  window.addEventListener("pointermove", move);
  window.addEventListener("pointerup", up);
  window.addEventListener("pointercancel", up);

  stop = () => {
    window.removeEventListener("pointermove", move);
    window.removeEventListener("pointerup", up);
    window.removeEventListener("pointercancel", up);
  };
}
