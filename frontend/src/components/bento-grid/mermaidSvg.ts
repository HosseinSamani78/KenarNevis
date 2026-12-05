export interface DiagramNode {
  id: string;
  label: string;
  shape: 'rect' | 'round' | 'diamond' | 'circle';
  layer: number;
  order: number;
}

export interface DiagramEdge {
  from: string;
  to: string;
  label?: string;
  dashed?: boolean;
  directed: boolean;
}

export interface SequenceMessage {
  from: string;
  to: string;
  label: string;
  dashed: boolean;
}

export type ParsedDiagram =
  | {
      kind: 'flowchart';
      direction: 'TD' | 'TB' | 'LR' | 'RL' | 'BT';
      nodes: DiagramNode[];
      edges: DiagramEdge[];
    }
  | {
      kind: 'sequence';
      participants: string[];
      messages: SequenceMessage[];
    }
  | {
      kind: 'empty';
    };

function parseNodeToken(token: string): { id: string; label?: string; shape?: DiagramNode['shape'] } {
  const trimmed = token.trim();
  const patterns: Array<{ regex: RegExp; shape: DiagramNode['shape'] }> = [
    { regex: /^([A-Za-z0-9_.-]+)\(\((.+)\)\)$/, shape: 'circle' },
    { regex: /^([A-Za-z0-9_.-]+)\[(.+)\]$/, shape: 'rect' },
    { regex: /^([A-Za-z0-9_.-]+)\((.+)\)$/, shape: 'round' },
    { regex: /^([A-Za-z0-9_.-]+)\{(.+)\}$/, shape: 'diamond' },
  ];
  for (const { regex, shape } of patterns) {
    const m = trimmed.match(regex);
    if (m) {
      return { id: m[1], label: m[2].replace(/^["']|["']$/g, '').trim(), shape };
    }
  }
  const idOnly = trimmed.match(/^([A-Za-z0-9_.-]+)/);
  return { id: idOnly ? idOnly[1] : trimmed };
}

export function parseMermaidDiagram(source: string): ParsedDiagram {
  const lines = source
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0 && !l.startsWith('%%'));

  if (lines.length === 0) return { kind: 'empty' };

  const header = lines[0];
  if (/^sequenceDiagram\b/i.test(header)) {
    const participants: string[] = [];
    const messages: SequenceMessage[] = [];
    const ensureParticipant = (name: string) => {
      if (!participants.includes(name)) participants.push(name);
    };

    for (const line of lines.slice(1)) {
      const partMatch = line.match(/^participant\s+([A-Za-z0-9_.-]+)(?:\s+as\s+(.+))?$/i);
      if (partMatch) {
        ensureParticipant(partMatch[2]?.trim() || partMatch[1]);
        continue;
      }
      const msgMatch = line.match(/^([A-Za-z0-9_.-]+)\s*(-->>|->>|-->|->)\s*([A-Za-z0-9_.-]+)\s*:\s*(.*)$/);
      if (msgMatch) {
        const [, from, arrow, to, label] = msgMatch;
        ensureParticipant(from);
        ensureParticipant(to);
        messages.push({
          from,
          to,
          label: label.trim(),
          dashed: arrow.startsWith('--'),
        });
      }
    }

    if (participants.length === 0) return { kind: 'empty' };
    return { kind: 'sequence', participants, messages };
  }

  const dirMatch = header.match(/^(?:graph|flowchart)\s+(TD|TB|LR|RL|BT)\b/i);
  const direction = (dirMatch ? dirMatch[1].toUpperCase() : 'TD') as
    | 'TD'
    | 'TB'
    | 'LR'
    | 'RL'
    | 'BT';

  const nodeMap = new Map<string, DiagramNode>();
  const edges: DiagramEdge[] = [];

  const upsertNode = (token: string) => {
    const parsed = parseNodeToken(token);
    if (!parsed.id) return '';
    const existing = nodeMap.get(parsed.id);
    if (existing) {
      if (parsed.label) existing.label = parsed.label;
      if (parsed.shape) existing.shape = parsed.shape;
    } else {
      nodeMap.set(parsed.id, {
        id: parsed.id,
        label: parsed.label ?? parsed.id,
        shape: parsed.shape ?? 'rect',
        layer: 0,
        order: nodeMap.size,
      });
    }
    return parsed.id;
  };

  const bodyLines = /^(?:graph|flowchart)\b/i.test(header) ? lines.slice(1) : lines;
  for (const line of bodyLines) {
    if (/^(?:subgraph|end|style|classDef|class|linkStyle)\b/i.test(line)) continue;

    // Match `A[Label] -->|edge label| B[Other]` or `A --- B` or `A -.-> B` or `A ==> B`
    const edgeMatch = line.match(
      /^(.+?)\s*(-->|==>|\.-\.->|-\.->|---)\s*(?:\|([^|]+)\|\s*)?(.+)$/,
    );
    if (edgeMatch) {
      const [, rawFrom, arrow, edgeLabel, rawTo] = edgeMatch;
      const from = upsertNode(rawFrom);
      const to = upsertNode(rawTo);
      if (from && to) {
        edges.push({
          from,
          to,
          label: edgeLabel?.trim(),
          dashed: arrow.includes('.'),
          directed: arrow !== '---',
        });
      }
    } else {
      upsertNode(line);
    }
  }

  if (nodeMap.size === 0) return { kind: 'empty' };

  // Compute topological depth layers cleanly
  const inDegree = new Map<string, number>();
  for (const id of nodeMap.keys()) inDegree.set(id, 0);
  for (const e of edges) {
    if (e.from !== e.to) {
      inDegree.set(e.to, (inDegree.get(e.to) ?? 0) + 1);
    }
  }

  const queue: string[] = [];
  for (const [id, deg] of inDegree.entries()) {
    if (deg === 0) queue.push(id);
  }

  const visited = new Set<string>();
  while (queue.length > 0) {
    const curr = queue.shift()!;
    visited.add(curr);
    const currLayer = nodeMap.get(curr)!.layer;
    for (const e of edges) {
      if (e.from === curr && e.to !== curr) {
        const nextNode = nodeMap.get(e.to)!;
        nextNode.layer = Math.max(nextNode.layer, currLayer + 1);
        if (!visited.has(e.to)) {
          queue.push(e.to);
        }
      }
    }
  }

  return {
    kind: 'flowchart',
    direction,
    nodes: Array.from(nodeMap.values()),
    edges,
  };
}
