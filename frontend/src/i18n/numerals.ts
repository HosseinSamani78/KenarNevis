/**
 * Numeral system conversion utilities
 * Converts between Latin (Western) and Arabic-Indic (Eastern Arabic) numerals
 */

export type NumeralSystem = 'latin' | 'arabic-indic';

/**
 * Convert Western (Latin) numerals to Arabic-Indic numerals
 */
export function toArabicIndicNumerals(input: string): string {
  return input.replace(/[0-9]/g, (digit) => {
    const code = digit.charCodeAt(0);
    // Arabic-Indic numerals start at U+0660 (۰)
    return String.fromCharCode(0x0660 + (code - 0x0030));
  });
}

/**
 * Convert Arabic-Indic numerals to Western (Latin) numerals
 */
export function toLatinNumerals(input: string): string {
  return input.replace(/[۰-۹]/g, (digit) => {
    const code = digit.charCodeAt(0);
    // Latin numerals start at U+0030 (0)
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