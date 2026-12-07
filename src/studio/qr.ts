// Zero-dependency ISO/IEC 18004 Byte-mode Level-L QR SVG encoder (Versions 1..14)

interface QrVersionTableEntry {
  version: number;
  totalCodewords: number;
  ecCodewordsPerBlock: number;
  group1Blocks: number;
  group1DataCodewords: number;
  group2Blocks: number;
  group2DataCodewords: number;
  alignmentPositions: readonly number[];
}

const LEVEL_L_VERSIONS: readonly QrVersionTableEntry[] = [
  { version: 1, totalCodewords: 26, ecCodewordsPerBlock: 7, group1Blocks: 1, group1DataCodewords: 19, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [] },
  { version: 2, totalCodewords: 44, ecCodewordsPerBlock: 10, group1Blocks: 1, group1DataCodewords: 34, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 18] },
  { version: 3, totalCodewords: 70, ecCodewordsPerBlock: 15, group1Blocks: 1, group1DataCodewords: 55, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 22] },
  { version: 4, totalCodewords: 100, ecCodewordsPerBlock: 20, group1Blocks: 1, group1DataCodewords: 80, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 26] },
  { version: 5, totalCodewords: 134, ecCodewordsPerBlock: 26, group1Blocks: 1, group1DataCodewords: 108, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 30] },
  { version: 6, totalCodewords: 172, ecCodewordsPerBlock: 18, group1Blocks: 2, group1DataCodewords: 68, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 34] },
  { version: 7, totalCodewords: 196, ecCodewordsPerBlock: 20, group1Blocks: 2, group1DataCodewords: 78, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 22, 38] },
  { version: 8, totalCodewords: 242, ecCodewordsPerBlock: 24, group1Blocks: 2, group1DataCodewords: 97, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 24, 42] },
  { version: 9, totalCodewords: 292, ecCodewordsPerBlock: 30, group1Blocks: 2, group1DataCodewords: 116, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 26, 46] },
  { version: 10, totalCodewords: 346, ecCodewordsPerBlock: 18, group1Blocks: 2, group1DataCodewords: 68, group2Blocks: 2, group2DataCodewords: 69, alignmentPositions: [6, 28, 50] },
  { version: 11, totalCodewords: 404, ecCodewordsPerBlock: 20, group1Blocks: 4, group1DataCodewords: 81, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 30, 54] },
  { version: 12, totalCodewords: 466, ecCodewordsPerBlock: 24, group1Blocks: 2, group1DataCodewords: 92, group2Blocks: 2, group2DataCodewords: 93, alignmentPositions: [6, 32, 58] },
  { version: 13, totalCodewords: 532, ecCodewordsPerBlock: 26, group1Blocks: 4, group1DataCodewords: 107, group2Blocks: 0, group2DataCodewords: 0, alignmentPositions: [6, 34, 62] },
  { version: 14, totalCodewords: 581, ecCodewordsPerBlock: 30, group1Blocks: 3, group1DataCodewords: 115, group2Blocks: 1, group2DataCodewords: 116, alignmentPositions: [6, 26, 46, 66] },
];

const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
(() => {
  let x = 1;
  for (let i = 0; i < 255; i++) {
    GF_EXP[i] = x;
    GF_LOG[x] = i;
    x <<= 1;
    if (x & 0x100) {
      x ^= 0x11d;
    }
  }
  for (let i = 255; i < 512; i++) {
    GF_EXP[i] = GF_EXP[i - 255]!;
  }
})();

function gfMul(a: number, b: number): number {
  if (a === 0 || b === 0) return 0;
  return GF_EXP[GF_LOG[a]! + GF_LOG[b]!]!;
}

function rsGeneratorPoly(degree: number): Uint8Array {
  let poly = new Uint8Array([1]);
  for (let i = 0; i < degree; i++) {
    const next = new Uint8Array(poly.length + 1);
    const factor = GF_EXP[i]!;
    for (let j = 0; j < poly.length; j++) {
      next[j] = (next[j]! ^ poly[j]!) & 0xff;
      next[j + 1] = (next[j + 1]! ^ gfMul(poly[j]!, factor)) & 0xff;
    }
    poly = next;
  }
  return poly;
}

function rsComputeEcc(data: Uint8Array, ecCount: number): Uint8Array {
  const gen = rsGeneratorPoly(ecCount);
  const rem = new Uint8Array(ecCount);
  for (const byte of data) {
    const factor = (byte ^ rem[0]!) & 0xff;
    rem.copyWithin(0, 1);
    rem[ecCount - 1] = 0;
    for (let j = 0; j < ecCount; j++) {
      rem[j] = (rem[j]! ^ gfMul(gen[j + 1]!, factor)) & 0xff;
    }
  }
  return rem;
}

function selectVersion(byteLength: number): QrVersionTableEntry {
  for (const entry of LEVEL_L_VERSIONS) {
    const dataCw =
      entry.group1Blocks * entry.group1DataCodewords +
      entry.group2Blocks * entry.group2DataCodewords;
    const countBits = entry.version >= 10 ? 16 : 8;
    const availablePayloadBits = dataCw * 8 - 4 - countBits;
    if (byteLength * 8 <= availablePayloadBits) {
      return entry;
    }
  }
  throw new Error(`QR payload length (${byteLength} bytes) exceeds Version 14 Level-L capacity.`);
}

function buildCodewords(bytes: Uint8Array, entry: QrVersionTableEntry): Uint8Array {
  const dataCw =
    entry.group1Blocks * entry.group1DataCodewords +
    entry.group2Blocks * entry.group2DataCodewords;
  const totalBits = dataCw * 8;
  const bits: number[] = [];

  const pushBits = (value: number, width: number) => {
    for (let i = width - 1; i >= 0; i--) {
      bits.push((value >>> i) & 1);
    }
  };

  // Mode: Byte (0100) + character count + raw UTF-8 bytes
  pushBits(0b0100, 4);
  pushBits(bytes.length, entry.version >= 10 ? 16 : 8);
  for (const b of bytes) {
    pushBits(b, 8);
  }

  // Terminator up to 4 zero bits
  const terminatorLen = Math.min(4, totalBits - bits.length);
  for (let i = 0; i < terminatorLen; i++) {
    bits.push(0);
  }
  // Pad to byte boundary
  while (bits.length % 8 !== 0) {
    bits.push(0);
  }

  const dataBytes = new Uint8Array(dataCw);
  const filledBytes = bits.length / 8;
  for (let i = 0; i < filledBytes; i++) {
    let val = 0;
    for (let b = 0; b < 8; b++) {
      val = (val << 1) | bits[i * 8 + b]!;
    }
    dataBytes[i] = val;
  }
  for (let i = filledBytes; i < dataCw; i++) {
    dataBytes[i] = (i - filledBytes) % 2 === 0 ? 0xec : 0x11;
  }

  // Split into RS blocks and interleave data + ECC codewords
  const blocks: Uint8Array[] = [];
  const eccBlocks: Uint8Array[] = [];
  let offset = 0;
  for (let i = 0; i < entry.group1Blocks; i++) {
    const slice = dataBytes.subarray(offset, offset + entry.group1DataCodewords);
    blocks.push(slice);
    eccBlocks.push(rsComputeEcc(slice, entry.ecCodewordsPerBlock));
    offset += entry.group1DataCodewords;
  }
  for (let i = 0; i < entry.group2Blocks; i++) {
    const slice = dataBytes.subarray(offset, offset + entry.group2DataCodewords);
    blocks.push(slice);
    eccBlocks.push(rsComputeEcc(slice, entry.ecCodewordsPerBlock));
    offset += entry.group2DataCodewords;
  }

  const out = new Uint8Array(entry.totalCodewords);
  let writeIdx = 0;
  const maxDataBlockLen = Math.max(
    entry.group1DataCodewords,
    entry.group2DataCodewords,
  );
  for (let col = 0; col < maxDataBlockLen; col++) {
    for (const block of blocks) {
      if (col < block.length) {
        out[writeIdx++] = block[col]!;
      }
    }
  }
  for (let col = 0; col < entry.ecCodewordsPerBlock; col++) {
    for (const ecc of eccBlocks) {
      out[writeIdx++] = ecc[col]!;
    }
  }
  return out;
}

function computeFormatBits(mask: number): number {
  // Error correction level L format bits = 01
  const data = (0b01 << 3) | (mask & 0b111);
  let rem = data << 10;
  for (let i = 14; i >= 10; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x537 << (i - 10);
    }
  }
  return ((data << 10) | rem) ^ 0x5412;
}

function computeVersionBits(version: number): number {
  let rem = version << 12;
  for (let i = 17; i >= 12; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x1f25 << (i - 12);
    }
  }
  return (version << 12) | rem;
}

function maskMatches(mask: number, r: number, c: number): boolean {
  switch (mask) {
    case 0: return (r + c) % 2 === 0;
    case 1: return r % 2 === 0;
    case 2: return c % 3 === 0;
    case 3: return (r + c) % 3 === 0;
    case 4: return (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0;
    case 5: return ((r * c) % 2) + ((r * c) % 3) === 0;
    case 6: return (((r * c) % 2) + ((r * c) % 3)) % 2 === 0;
    case 7: return (((r + c) % 2) + ((r * c) % 3)) % 2 === 0;
    default: return false;
  }
}

function penaltyScore(grid: boolean[][], size: number): number {
  let penalty = 0;

  // Rule 1 & Rule 3: runs & finder-like patterns in rows and columns
  const countLineRunsAndFinder = (isRow: boolean) => {
    for (let i = 0; i < size; i++) {
      let runColor = false;
      let runLen = 0;
      let bits = 0;
      for (let j = 0; j < size; j++) {
        const dark = isRow ? grid[i]![j]! : grid[j]![i]!;
        if (dark === runColor) {
          runLen++;
          if (runLen === 5) penalty += 3;
          else if (runLen > 5) penalty += 1;
        } else {
          runColor = dark;
          runLen = 1;
        }
        bits = ((bits << 1) | (dark ? 1 : 0)) & 0x7ff;
        if (j >= 10 && (bits === 0x5d0 || bits === 0x05d)) {
          penalty += 40;
        }
      }
    }
  };
  countLineRunsAndFinder(true);
  countLineRunsAndFinder(false);

  // Rule 2: 2x2 uniform blocks
  for (let r = 0; r < size - 1; r++) {
    for (let c = 0; c < size - 1; c++) {
      const v = grid[r]![c]!;
      if (
        grid[r]![c + 1]! === v &&
        grid[r + 1]![c]! === v &&
        grid[r + 1]![c + 1]! === v
      ) {
        penalty += 3;
      }
    }
  }

  // Rule 4: dark ratio balance
  let darkCount = 0;
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      if (grid[r]![c]!) darkCount++;
    }
  }
  const k = Math.floor(Math.abs(darkCount * 20 - size * size * 10) / (size * size));
  penalty += k * 10;
  return penalty;
}

function encodeQrMatrix(text: string): { size: number; modules: boolean[][] } {
  const bytes = new TextEncoder().encode(text);
  const entry = selectVersion(bytes.length);
  const size = 17 + entry.version * 4;
  const codewords = buildCodewords(bytes, entry);

  const isFunc = Array.from({ length: size }, () => new Array<boolean>(size).fill(false));
  const baseModules = Array.from({ length: size }, () => new Array<boolean>(size).fill(false));

  const setFunc = (r: number, c: number, dark: boolean) => {
    isFunc[r]![c] = true;
    baseModules[r]![c] = dark;
  };

  // Finder patterns + separators
  const drawFinder = (topR: number, leftC: number) => {
    for (let dr = -1; dr <= 7; dr++) {
      for (let dc = -1; dc <= 7; dc++) {
        const r = topR + dr;
        const c = leftC + dc;
        if (r < 0 || r >= size || c < 0 || c >= size) continue;
        const dist = Math.max(Math.abs(dr - 3), Math.abs(dc - 3));
        setFunc(r, c, dist !== 2 && dist !== 4);
      }
    }
  };
  drawFinder(0, 0);
  drawFinder(0, size - 7);
  drawFinder(size - 7, 0);

  // Alignment patterns
  const alignPos = entry.alignmentPositions;
  for (const ar of alignPos) {
    for (const ac of alignPos) {
      if (
        (ar <= 8 && ac <= 8) ||
        (ar <= 8 && ac >= size - 8) ||
        (ar >= size - 8 && ac <= 8)
      ) {
        continue;
      }
      for (let dr = -2; dr <= 2; dr++) {
        for (let dc = -2; dc <= 2; dc++) {
          const dist = Math.max(Math.abs(dr), Math.abs(dc));
          setFunc(ar + dr, ac + dc, dist !== 1);
        }
      }
    }
  }

  // Timing patterns
  for (let i = 8; i < size - 8; i++) {
    const dark = i % 2 === 0;
    if (!isFunc[6]![i]) setFunc(6, i, dark);
    if (!isFunc[i]![6]) setFunc(i, 6, dark);
  }

  // Dark module
  setFunc(size - 8, 8, true);

  // Reserve format info strips
  for (let i = 0; i <= 8; i++) {
    if (i !== 6) {
      if (!isFunc[8]![i]) setFunc(8, i, false);
      if (!isFunc[i]![8]) setFunc(i, 8, false);
    }
    if (i < 8) {
      setFunc(8, size - 1 - i, false);
    }
    if (i < 7) {
      setFunc(size - 1 - i, 8, false);
    }
  }

  // Version info (Versions 7..14)
  if (entry.version >= 7) {
    const vBits = computeVersionBits(entry.version);
    for (let i = 0; i < 18; i++) {
      const bit = ((vBits >>> i) & 1) === 1;
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      setFunc(a, b, bit);
      setFunc(b, a, bit);
    }
  }

  // Place data & ECC codewords in zigzag column pairs
  let bitIdx = 0;
  const totalDataBits = codewords.length * 8;
  for (let rightCol = size - 1; rightCol >= 1; rightCol -= 2) {
    if (rightCol === 6) rightCol = 5;
    const upward = ((rightCol + 1) & 2) === 0;
    for (let vert = 0; vert < size; vert++) {
      const r = upward ? size - 1 - vert : vert;
      for (let j = 0; j < 2; j++) {
        const c = rightCol - j;
        if (isFunc[r]![c]) continue;
        let dark = false;
        if (bitIdx < totalDataBits) {
          const byteVal = codewords[bitIdx >>> 3]!;
          dark = ((byteVal >>> (7 - (bitIdx & 7))) & 1) === 1;
          bitIdx++;
        }
        baseModules[r]![c] = dark;
      }
    }
  }

  // Pick lowest-penalty mask among 0..7
  let bestMask = 0;
  let bestScore = Number.POSITIVE_INFINITY;
  let bestGrid = baseModules;

  for (let mask = 0; mask < 8; mask++) {
    const candidate = baseModules.map((row, r) =>
      row.map((val, c) => (isFunc[r]![c] ? val : val !== maskMatches(mask, r, c))),
    );
    const fmt = computeFormatBits(mask);
    for (let i = 0; i < 15; i++) {
      const bit = ((fmt >>> i) & 1) === 1;
      if (i < 6) candidate[i]![8] = bit;
      else if (i < 8) candidate[i + 1]![8] = bit;
      else candidate[size - 15 + i]![8] = bit;

      if (i < 8) candidate[8]![size - 1 - i] = bit;
      else if (i < 9) candidate[8]![15 - i] = bit;
      else candidate[8]![14 - i] = bit;
    }

    const score = penaltyScore(candidate, size);
    if (score < bestScore) {
      bestScore = score;
      bestMask = mask;
      bestGrid = candidate;
    }
  }

  void bestMask;
  return { size, modules: bestGrid };
}

export function renderQrSvg(text: string, sizePx = 220): string {
  const { size, modules } = encodeQrMatrix(text);
  const quiet = 4;
  const viewBoxSize = size + quiet * 2;
  const px = Math.max(96, Math.round(sizePx));

  const pathParts: string[] = [];
  for (let r = 0; r < size; r++) {
    let c = 0;
    while (c < size) {
      if (!modules[r]![c]) {
        c++;
        continue;
      }
      const start = c;
      while (c < size && modules[r]![c]) {
        c++;
      }
      const len = c - start;
      pathParts.push(`M${start + quiet},${r + quiet}h${len}v1h-${len}z`);
    }
  }

  return [
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${viewBoxSize} ${viewBoxSize}" width="${px}" height="${px}" shape-rendering="crispEdges" role="img" aria-label="Design Studio Connect QR">`,
    `<rect width="${viewBoxSize}" height="${viewBoxSize}" fill="#FFFFFF"/>`,
    `<path d="${pathParts.join("")}" fill="#111318"/>`,
    `</svg>`,
  ].join("");
}
