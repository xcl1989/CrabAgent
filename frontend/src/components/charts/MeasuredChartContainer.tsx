import { useLayoutEffect, useRef, useState, type ReactNode } from "react";

interface Props {
  height?: number;
  fillHeight?: boolean;
  minHeight?: number;
  children: (size: { width: number; height: number }) => ReactNode;
}

/**
 * Supplies Recharts with explicit dimensions instead of its ResponsiveContainer.
 * It ignores hidden/zero-width layouts and only updates after a real resize.
 */
export function MeasuredChartContainer({ height = 280, fillHeight = false, minHeight, children }: Props) {
  const elementRef = useRef<HTMLDivElement>(null);
  const sizeRef = useRef<{ width: number; height: number }>({ width: 0, height });
  const frameRef = useRef<number | null>(null);
  const [size, setSize] = useState<{ width: number; height: number }>({ width: 0, height });

  useLayoutEffect(() => {
    const element = elementRef.current;
    if (!element) return;

    const update = (nextWidth: number, nextHeight: number) => {
      const roundedW = Math.floor(nextWidth);
      const effectiveH = fillHeight
        ? Math.max(minHeight ?? 200, Math.floor(nextHeight))
        : height;
      if (roundedW < 1) return;
      if (roundedW === sizeRef.current.width && effectiveH === sizeRef.current.height) return;
      sizeRef.current = { width: roundedW, height: effectiveH };
      setSize({ width: roundedW, height: effectiveH });
    };
    const scheduleUpdate = (nextWidth: number, nextHeight: number) => {
      if (frameRef.current !== null) cancelAnimationFrame(frameRef.current);
      frameRef.current = requestAnimationFrame(() => {
        frameRef.current = null;
        update(nextWidth, nextHeight);
      });
    };

    const rect = element.getBoundingClientRect();
    update(rect.width, rect.height);
    const observer = new ResizeObserver((entries) => {
      const cr = entries[0]?.contentRect;
      scheduleUpdate(cr?.width || 0, cr?.height || 0);
    });
    observer.observe(element);

    return () => {
      observer.disconnect();
      if (frameRef.current !== null) cancelAnimationFrame(frameRef.current);
    };
  }, [fillHeight, height, minHeight]);

  return (
    <div
      ref={elementRef}
      style={{
        width: "100%",
        height: fillHeight ? "100%" : height,
        minHeight: fillHeight ? (minHeight ?? height) : undefined,
      }}
    >
      {size.width > 0 && size.height > 0 && children(size)}
    </div>
  );
}
