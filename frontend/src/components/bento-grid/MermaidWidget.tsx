import { useId, useMemo } from 'react';
import type { ParseMarkdownResponse, Widget } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { parseMermaidDiagram } from './mermaidSvg';
import { resolveIndexedBlock } from './widgetBlockResolver';

interface MermaidWidgetProps {
  widget: Widget;
  typeLabel: string;
  parsedDocument: ParseMarkdownResponse | null;
}

function resolveDiagramSource(
  fragmentId: string | null | undefined,
  parsedDocument: ParseMarkdownResponse | null,
): string {
  const blocks = parsedDocument?.mermaid_blocks ?? [];
  const indexed = resolveIndexedBlock(blocks, fragmentId);
  if (indexed.block) return indexed.block.code;
  if (!indexed.isNumericIndex && fragmentId) return fragmentId;
  return blocks[0]?.code ?? '';
}

/** Mermaid: SVG flowchart & sequence diagram renderer. */
export function MermaidWidget({
  widget,
  typeLabel,
  parsedDocument,
}: MermaidWidgetProps) {
  const { t } = useI18n();
  const markerId = useId();
  const code = resolveDiagramSource(widget.fragment_id, parsedDocument);
  const diagram = useMemo(() => parseMermaidDiagram(code), [code]);

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className="widget-type-badge widget-type-mermaid">{typeLabel}</span>
      </div>
      <div className="widget-card-body">
        {diagram.kind === 'empty' ? (
          <p className="widget-content">{t('widget-no-mermaid')}</p>
        ) : diagram.kind === 'sequence' ? (
          (() => {
            const colW = 130;
            const width = Math.max(260, diagram.participants.length * colW + 40);
            const height = 80 + diagram.messages.length * 42;
            const posX = new Map<string, number>();
            diagram.participants.forEach((p, idx) => {
              posX.set(p, 65 + idx * colW);
            });
            return (
              <svg
                className="mermaid-svg"
                role="img"
                aria-label={typeLabel}
                viewBox={`0 0 ${width} ${height}`}
                direction="ltr"
              >
                <defs>
                  <marker
                    id={markerId}
                    markerWidth="8"
                    markerHeight="8"
                    refX="7"
                    refY="3"
                    orient="auto"
                  >
                    <path d="M0,0 L0,6 L8,3 z" fill="currentColor" />
                  </marker>
                </defs>
                {diagram.participants.map((p) => {
                  const x = posX.get(p)!;
                  return (
                    <g key={p}>
                      <rect
                        x={x - 45}
                        y={12}
                        width={90}
                        height={28}
                        rx={6}
                        fill="var(--bg-tertiary)"
                        stroke="var(--border-color)"
                      />
                      <text x={x} y={30} textAnchor="middle" fontSize="12" fill="currentColor">
                        {p}
                      </text>
                      <line
                        x1={x}
                        y1={40}
                        x2={x}
                        y2={height - 12}
                        stroke="var(--border-color)"
                        strokeDasharray="4 3"
                      />
                    </g>
                  );
                })}
                {diagram.messages.map((msg, idx) => {
                  const x1 = posX.get(msg.from) ?? 65;
                  const x2 = posX.get(msg.to) ?? 195;
                  const y = 72 + idx * 42;
                  return (
                    <g key={`${msg.from}-${msg.to}-${idx}`}>
                      <line
                        x1={x1}
                        y1={y}
                        x2={x2}
                        y2={y}
                        stroke="currentColor"
                        strokeWidth="1.5"
                        strokeDasharray={msg.dashed ? '4 3' : undefined}
                        markerEnd={`url(#${markerId})`}
                      />
                      {msg.label && (
                        <text
                          x={(x1 + x2) / 2}
                          y={y - 6}
                          textAnchor="middle"
                          fontSize="11"
                          fill="currentColor"
                        >
                          {msg.label}
                        </text>
                      )}
                    </g>
                  );
                })}
              </svg>
            );
          })()
        ) : (
          (() => {
            const isHorizontal = diagram.direction === 'LR' || diagram.direction === 'RL';
            const layers = new Map<number, typeof diagram.nodes>();
            for (const n of diagram.nodes) {
              const list = layers.get(n.layer) ?? [];
              list.push(n);
              layers.set(n.layer, list);
            }
            const maxLayer = Math.max(...Array.from(layers.keys()));
            const nodeW = 112;
            const nodeH = 38;
            const gapMain = 46;
            const gapCross = 28;
            const maxCrossCount = Math.max(
              1,
              ...Array.from(layers.values()).map((l) => l.length),
            );

            const positions = new Map<string, { x: number; y: number }>();
            for (const [layerIdx, list] of layers.entries()) {
              list.sort((a, b) => a.order - b.order);
              const effectiveLayer =
                diagram.direction === 'RL' || diagram.direction === 'BT'
                  ? maxLayer - layerIdx
                  : layerIdx;
              list.forEach((node, idx) => {
                if (isHorizontal) {
                  const x = 20 + effectiveLayer * (nodeW + gapMain);
                  const y = 20 + idx * (nodeH + gapCross);
                  positions.set(node.id, { x, y });
                } else {
                  const x = 20 + idx * (nodeW + gapCross);
                  const y = 20 + effectiveLayer * (nodeH + gapMain);
                  positions.set(node.id, { x, y });
                }
              });
            }

            const width = isHorizontal
              ? 40 + (maxLayer + 1) * nodeW + maxLayer * gapMain
              : 40 + maxCrossCount * nodeW + Math.max(0, maxCrossCount - 1) * gapCross;
            const height = isHorizontal
              ? 40 + maxCrossCount * nodeH + Math.max(0, maxCrossCount - 1) * gapCross
              : 40 + (maxLayer + 1) * nodeH + maxLayer * gapMain;

            return (
              <svg
                className="mermaid-svg"
                role="img"
                aria-label={typeLabel}
                viewBox={`0 0 ${width} ${height}`}
                direction="ltr"
              >
                <defs>
                  <marker
                    id={markerId}
                    markerWidth="8"
                    markerHeight="8"
                    refX="7"
                    refY="3"
                    orient="auto"
                  >
                    <path d="M0,0 L0,6 L8,3 z" fill="currentColor" />
                  </marker>
                </defs>
                {diagram.edges.map((edge, idx) => {
                  const fromPos = positions.get(edge.from);
                  const toPos = positions.get(edge.to);
                  if (!fromPos || !toPos) return null;
                  const x1 = fromPos.x + nodeW / 2;
                  const y1 = fromPos.y + nodeH / 2;
                  const x2 = toPos.x + nodeW / 2;
                  const y2 = toPos.y + nodeH / 2;
                  return (
                    <g key={`${edge.from}-${edge.to}-${idx}`}>
                      <line
                        x1={x1}
                        y1={y1}
                        x2={x2}
                        y2={y2}
                        stroke="currentColor"
                        strokeWidth="1.5"
                        strokeDasharray={edge.dashed ? '4 3' : undefined}
                        markerEnd={edge.directed ? `url(#${markerId})` : undefined}
                      />
                      {edge.label && (
                        <text
                          x={(x1 + x2) / 2}
                          y={(y1 + y2) / 2 - 4}
                          textAnchor="middle"
                          fontSize="11"
                          fill="currentColor"
                        >
                          {edge.label}
                        </text>
                      )}
                    </g>
                  );
                })}
                {diagram.nodes.map((node) => {
                  const pos = positions.get(node.id)!;
                  const cx = pos.x + nodeW / 2;
                  const cy = pos.y + nodeH / 2;
                  return (
                    <g key={node.id}>
                      {node.shape === 'diamond' ? (
                        <polygon
                          points={`${cx},${pos.y} ${pos.x + nodeW},${cy} ${cx},${pos.y + nodeH} ${pos.x},${cy}`}
                          fill="var(--bg-tertiary)"
                          stroke="var(--accent)"
                          strokeWidth="1.5"
                        />
                      ) : node.shape === 'circle' ? (
                        <ellipse
                          cx={cx}
                          cy={cy}
                          rx={nodeW / 2}
                          ry={nodeH / 2}
                          fill="var(--bg-tertiary)"
                          stroke="var(--accent)"
                          strokeWidth="1.5"
                        />
                      ) : (
                        <rect
                          x={pos.x}
                          y={pos.y}
                          width={nodeW}
                          height={nodeH}
                          rx={node.shape === 'round' ? 16 : 6}
                          fill="var(--bg-tertiary)"
                          stroke="var(--accent)"
                          strokeWidth="1.5"
                        />
                      )}
                      <text
                        x={cx}
                        y={cy + 4}
                        textAnchor="middle"
                        fontSize="12"
                        fill="var(--text-primary)"
                      >
                        {node.label}
                      </text>
                    </g>
                  );
                })}
              </svg>
            );
          })()
        )}
      </div>
    </div>
  );
}
