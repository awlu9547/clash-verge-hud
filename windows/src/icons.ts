export type IconName =
  | "shield"
  | "shieldAlert"
  | "shieldSlash"
  | "shieldCheck"
  | "globe"
  | "bolt"
  | "boltSlash"
  | "wifiAlert"
  | "alertTriangle"
  | "flame"
  | "pin"
  | "pinFilled"
  | "refresh"
  | "power"
  | "search"
  | "xmark"
  | "chevronRight"
  | "chevronDown"
  | "chevronUp"
  | "trash"
  | "wand"
  | "sliders"
  | "compass"
  | "checkCircle"
  | "circle"
  | "info"
  | "bypass";

const PATHS: Record<IconName, string> = {
  shield:
    '<path d="M12 2.8 4.5 6v5.2c0 4.7 3.2 8.9 7.5 10 4.3-1.1 7.5-5.3 7.5-10V6L12 2.8Z"/><path d="M12 2.8v18.4" opacity="0.5"/>',
  shieldAlert:
    '<path d="M12 2.8 4.5 6v5.2c0 4.7 3.2 8.9 7.5 10 4.3-1.1 7.5-5.3 7.5-10V6L12 2.8Z"/><path d="M12 8.2v4.6"/><circle cx="12" cy="15.7" r="0.8" fill="currentColor" stroke="none"/>',
  shieldSlash:
    '<path d="M12 2.8 4.5 6v5.2c0 4.7 3.2 8.9 7.5 10 1.9-.5 3.6-1.6 4.9-3.1"/><path d="M19.5 11.2V6L12 2.8"/><path d="M3.5 3.5 20.5 20.5"/>',
  shieldCheck:
    '<path d="M12 2.8 4.5 6v5.2c0 4.7 3.2 8.9 7.5 10 4.3-1.1 7.5-5.3 7.5-10V6L12 2.8Z"/><path d="m8.8 12.2 2.2 2.2 4.3-4.6"/>',
  globe:
    '<circle cx="12" cy="12" r="9"/><path d="M3.5 12h17"/><path d="M12 3a14 14 0 0 1 0 18"/><path d="M12 3a14 14 0 0 0 0 18"/>',
  bolt: '<path d="M13 2.5 4.8 13h6.4L10.5 21.5 19.2 11h-6.4L13 2.5Z"/>',
  boltSlash:
    '<path d="M13 2.5 9.2 7.4"/><path d="M19.2 11h-5.1"/><path d="M11.2 13H4.8l3.1-4"/><path d="M10.5 21.5 15 16"/><path d="M3.5 3.5 20.5 20.5"/>',
  wifiAlert:
    '<path d="M3.5 9.5a12.5 12.5 0 0 1 17 0"/><path d="M7 13a7.8 7.8 0 0 1 10 0"/><path d="M12 16.5v-5"/><circle cx="12" cy="19" r="0.9" fill="currentColor" stroke="none"/>',
  alertTriangle:
    '<path d="M10.4 4.2 2.9 17.4A1.8 1.8 0 0 0 4.5 20h15a1.8 1.8 0 0 0 1.6-2.6L13.6 4.2a1.8 1.8 0 0 0-3.2 0Z"/><path d="M12 9.2v4.3"/><circle cx="12" cy="16.4" r="0.8" fill="currentColor" stroke="none"/>',
  flame:
    '<path d="M12.3 2.8c.5 3.3-2.3 5-2.3 7.7 0 1.4 1 2.5 2.4 2.5 1.7 0 2.8-1.5 2.8-3.6 2.1 1.6 3.3 4 3.3 6.4A6.5 6.5 0 0 1 5.5 16c0-4.2 2.9-7.9 6.8-13.2Z"/>',
  pin: '<path d="m15.5 4.5 4 4-2 2-1.5-.5-3.5 3.5.5 2.5-1.5 1.5-3-3-4 4-.5-.5 4-4-3-3 1.5-1.5 2.5.5 3.5-3.5-.5-1.5 2-2Z"/>',
  pinFilled:
    '<path fill="currentColor" d="m15.5 4.5 4 4-2 2-1.5-.5-3.5 3.5.5 2.5-1.5 1.5-3-3-4 4-.5-.5 4-4-3-3 1.5-1.5 2.5.5 3.5-3.5-.5-1.5 2-2Z"/>',
  refresh:
    '<path d="M20 12a8 8 0 1 1-2.3-5.6"/><path d="M20 4.5v4.8h-4.8"/>',
  power: '<path d="M12 3.5v8"/><path d="M6.8 6.4a8 8 0 1 0 10.4 0"/>',
  search: '<circle cx="11" cy="11" r="6.8"/><path d="m16.2 16.2 4.3 4.3"/>',
  xmark: '<path d="M6 6 18 18"/><path d="M18 6 6 18"/>',
  chevronRight: '<path d="m9 6 6 6-6 6"/>',
  chevronDown: '<path d="m6 9 6 6 6-6"/>',
  chevronUp: '<path d="m6 15 6-6 6 6"/>',
  trash:
    '<path d="M4.5 7h15"/><path d="M9.5 7V4.8h5V7"/><path d="M6.8 7l.8 12.2a1.5 1.5 0 0 0 1.5 1.3h5.8a1.5 1.5 0 0 0 1.5-1.3L17.2 7"/>',
  wand: '<path d="m4.5 19.5 10-10"/><path d="m14 5 1-2.5L16 5l2.5 1L16 7l-1 2.5L14 7l-2.5-1L14 5Z"/><path d="M18.5 12.5v2"/><path d="M17.5 13.5h2"/>',
  sliders:
    '<path d="M4 7h16"/><path d="M4 12h16"/><path d="M4 17h16"/><circle cx="9" cy="7" r="2" fill="currentColor"/><circle cx="15" cy="12" r="2" fill="currentColor"/><circle cx="10" cy="17" r="2" fill="currentColor"/>',
  compass:
    '<circle cx="12" cy="12" r="9"/><polygon points="15.8 8.2 13.5 13.5 8.2 15.8 10.5 10.5 15.8 8.2"/>',
  checkCircle:
    '<circle cx="12" cy="12" r="9"/><path d="m8.8 12.3 2.2 2.2 4.3-4.6"/>',
  circle: '<circle cx="12" cy="12" r="8.5"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 10.8v5.2"/><circle cx="12" cy="7.8" r="0.8" fill="currentColor" stroke="none"/>',
  bypass:
    '<path d="M5 18V9.5a4.5 4.5 0 0 1 4.5-4.5H19"/><path d="m15.5 2 3.5 3-3.5 3"/>'
};

export function iconSvg(name: IconName, size = 13, className = ""): string {
  const cls = className ? ` class="cvh-icon ${className}"` : ' class="cvh-icon"';
  return `<svg${cls} width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${PATHS[name]}</svg>`;
}
