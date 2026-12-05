/**
 * Numeral system conversion utilities
 * Converts between Latin (Western) and Arabic-Indic (Eastern Arabic) numerals
 */

import type { NumeralSystem } from '../types/ipc';

export type { NumeralSystem };

/**
 * Convert Western (Latin) and Eastern Arabic (٠–٩) numerals to Persian
 * Arabic-Indic numerals (U+06F0–U+06F9), matching Rust's localization module.
 */
export function toArabicIndicNumerals(input: string): string {
  return input
    .replace(/[0-9]/g, (digit) => {
      const code = digit.charCodeAt(0);
      return String.fromCharCode(0x06f0 + (code - 0x0030));
    })
    .replace(/[٠-٩]/g, (digit) => {
      const code = digit.charCodeAt(0);
      return String.fromCharCode(0x06f0 + (code - 0x0660));
    });
}

/**
 * Convert Arabic-Indic numerals (both U+06F0–U+06F9 and U+0660–U+0669)
 * to Western (Latin) numerals.
 */
export function toLatinNumerals(input: string): string {
  return input
    .replace(/[۰-۹]/g, (digit) => {
      const code = digit.charCodeAt(0);
      return String.fromCharCode(0x0030 + (code - 0x06f0));
    })
    .replace(/[٠-٩]/g, (digit) => {
      const code = digit.charCodeAt(0);
      return String.fromCharCode(0x0030 + (code - 0x0660));
    });
}

/**
 * Format numerals based on the numeral system setting
 */
export function formatNumerals(input: string, system: NumeralSystem): string {
  switch (system) {
    case 'latin':
      return toLatinNumerals(input);
    case 'arabic-indic':
      return toArabicIndicNumerals(input);
    default:
      return input;
  }
}

/**
 * Get the opposite numeral system
 */
export function getOppositeNumeralSystem(system: NumeralSystem): NumeralSystem {
  return system === 'latin' ? 'arabic-indic' : 'latin';
}

/**
 * Numeral system display labels
 */
export const NUMERAL_SYSTEM_LABELS: Record<NumeralSystem, string> = {
  'latin': 'Latin (123)',
  'arabic-indic': 'Arabic-Indic (۱۲۳)',
};