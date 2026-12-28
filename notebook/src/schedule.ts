// Redraw on animation frames, one draw in flight at a time: requests during a draw make one more.
export function frameScheduler(draw: () => void | Promise<void>): () => void {
  let pending = false;
  let running = false;
  const run = async () => {
    pending = false;
    running = true;
    try {
      await draw();
    } finally {
      running = false;
      if (pending) requestAnimationFrame(() => void run());
    }
  };
  return () => {
    if (pending) return;
    pending = true;
    if (!running) requestAnimationFrame(() => void run());
  };
}
