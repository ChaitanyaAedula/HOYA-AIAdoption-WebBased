import { useEffect, useRef } from "react";

export interface StreamLine {
  kind: "stdout" | "stderr" | "info" | "usage" | "exit";
  text: string;
}

interface Props {
  lines: StreamLine[];
}

export function StreamOutput({ lines }: Props) {
  const endRef = useRef<HTMLDivElement>(null);
  const bodyRef = useRef<HTMLDivElement>(null);

  // Auto-scroll to the bottom whenever new lines arrive.
  useEffect(() => {
    endRef.current?.scrollIntoView({ block: "end" });
  }, [lines]);

  return (
    <div className="terminal">
      <div className="terminal-header">
        <span className="terminal-dot terminal-dot--r" />
        <span className="terminal-dot terminal-dot--y" />
        <span className="terminal-dot terminal-dot--g" />
        <span className="terminal-title">generation output</span>
      </div>
      <div className="terminal-body" ref={bodyRef}>
        {lines.length === 0 ? (
          <div className="terminal-line terminal-line--info">Waiting for a run…</div>
        ) : (
          lines.map((l, i) => (
            <div key={i} className={`terminal-line terminal-line--${l.kind}`}>
              {l.text}
            </div>
          ))
        )}
        <div ref={endRef} />
      </div>
    </div>
  );
}
