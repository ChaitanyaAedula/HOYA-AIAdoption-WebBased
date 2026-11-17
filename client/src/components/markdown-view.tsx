import { marked } from "marked";
import mermaid from "mermaid";
import { useEffect, useMemo, useRef } from "react";

mermaid.initialize({ startOnLoad: false, theme: "dark" });

interface Props {
  source: string;
}

export function MarkdownView({ source }: Props) {
  const containerRef = useRef<HTMLDivElement>(null);

  const html = useMemo(() => marked.parse(source, { async: false }) as string, [source]);

  useEffect(() => {
    const root = containerRef.current;
    if (!root) return;

    // marked emits ```mermaid blocks as <pre><code class="language-mermaid">.
    const blocks = Array.from(root.querySelectorAll<HTMLElement>("code.language-mermaid"));
    if (blocks.length === 0) return;

    let cancelled = false;
    void (async () => {
      for (let i = 0; i < blocks.length; i++) {
        const code = blocks[i];
        const src = code.textContent ?? "";
        const id = `mermaid-${Date.now()}-${i}`;
        try {
          const { svg } = await mermaid.render(id, src);
          if (cancelled) return;
          const wrapper = document.createElement("div");
          wrapper.className = "mermaid-rendered";
          wrapper.innerHTML = svg;
          code.parentElement?.replaceWith(wrapper);
        } catch (err) {
          code.classList.add("mermaid-error");
          code.title = String(err);
        }
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [html]);

  return <div ref={containerRef} className="markdown-view" dangerouslySetInnerHTML={{ __html: html }} />;
}
