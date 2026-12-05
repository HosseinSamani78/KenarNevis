import { describe, expect, it } from 'vitest';
import {
  formatNumerals,
  toArabicIndicNumerals,
  toLatinNumerals,
} from './numerals';

describe('numerals', () => {
  it('converts Latin digits to Persian Arabic-Indic digits (U+06F0–U+06F9)', () => {
    expect(toArabicIndicNumerals('0123456789')).toBe('۰۱۲۳۴۵۶۷۸۹');
    expect(toArabicIndicNumerals('1403-01-01')).toBe('۱۴۰۳-۰۱-۰۱');
  });

  it('converts Persian Arabic-Indic digits back to Latin digits', () => {
    expect(toLatinNumerals('۰۱۲۳۴۵۶۷۸۹')).toBe('0123456789');
    expect(toLatinNumerals('۱۴۰۳-۰۱-۰۱')).toBe('1403-01-01');
  });

  it('normalizes Eastern Arabic digits (٠–٩) to Latin when formatting latin', () => {
    expect(toLatinNumerals('٠١٢٣٤٥٦٧٨٩')).toBe('0123456789');
  });

  it('formats mixed text according to NumeralSystem', () => {
    expect(formatNumerals('Version 2.0 (1403)', 'arabic-indic')).toBe('Version ۲.۰ (۱۴۰۳)');
    expect(formatNumerals('نسخه ۲.۰ (۱۴۰۳)', 'latin')).toBe('نسخه 2.0 (1403)');
  });
});
