import fs from 'node:fs';
import path from 'node:path';
import { expect, test } from './tauriHarness';
import { ELEMENT_KEY } from './webdriverClient';

interface FontSettingsPayload {
  family: string;
  fallback_family: string;
  size: number;
  weight: number;
  line_height: number;
  letter_spacing: number;
  rtl_override: boolean;
}

interface LocaleSettingsPayload {
  locale: 'en' | 'fa';
  numeral_system: 'latin' | 'arabic-indic';
  calendar_system: 'gregorian' | 'jalali';
}

interface AppSettingsPayload {
  schema_version: number;
  font_settings: FontSettingsPayload;
  locale_settings: LocaleSettingsPayload;
}

interface WidgetPayload {
  id: string;
  note_id: string;
  widget_type: string;
  coordinates: Record<string, { col_start: number }>;
}

interface ElementTypography {
  fontFamily: string;
  fontSize: string;
  lineHeight: string;
  direction: string;
}

test.describe('FontSettings, PersianLocalization RTL mirroring, Jalali dates, and relaunch E2E', () => {
  test('updates FontSettings, switches PersianLocalization with RTL mirroring and Jalali/numerals, survives relaunch, and toggles back to English', async ({
    tauriApp,
  }) => {
    await tauriApp.waitForWorkspaceReady();
    const settingsPath = path.join(tauriApp.dataDir, 'settings.json');

    const readTypography = (elementId: string) =>
      tauriApp.client.executeScript<ElementTypography>(
        `
          const el = arguments[0];
          const cs = window.getComputedStyle(el);
          return {
            fontFamily: el.style.fontFamily || cs.fontFamily,
            fontSize: el.style.fontSize || cs.fontSize,
            lineHeight: el.style.lineHeight || cs.lineHeight,
            direction: el.style.direction || cs.direction,
          };
        `,
        [{ [ELEMENT_KEY]: elementId }],
      );

    const readRootDirLang = () =>
      tauriApp.client.executeScript<{ dir: string; lang: string }>(
        'return { dir: document.documentElement.dir, lang: document.documentElement.lang };',
      );

    const waitForPersistedSettings = (
      predicate: (settings: AppSettingsPayload) => boolean,
      description: string,
    ) =>
      tauriApp.client.waitFor(
        async () => {
          if (!fs.existsSync(settingsPath)) return null;
          const parsed = JSON.parse(fs.readFileSync(settingsPath, 'utf8')) as AppSettingsPayload;
          return predicate(parsed) ? parsed : null;
        },
        { description },
      );

    const waitForNoteMetaDates = (mode: 'gregorian' | 'jalali', description: string) =>
      tauriApp.client.waitFor(
        async () => {
          const metaText = await tauriApp.client.getText(
            await tauriApp.client.findElement('.note-meta'),
          );
          if (mode === 'jalali') {
            const jalaliMatches = metaText.match(/۱[۳۴][۰-۹]{2}-[۰-۹]{2}-[۰-۹]{2}/g) ?? [];
            return jalaliMatches.length >= 2 && !/\d{4}-\d{2}-\d{2}/.test(metaText) ? true : null;
          }
          const latinMatches = metaText.match(/\d{4}-\d{2}-\d{2}/g) ?? [];
          return latinMatches.length >= 2 && !/[۰-۹]/.test(metaText) ? true : null;
        },
        { description },
      );

    const assertEditorTypography = async () => {
      await tauriApp.client.waitFor(
        async () => {
          const editorStyle = await readTypography(
            await tauriApp.client.findElement('.editor-textarea'),
          );
          const previewPaneStyle = await readTypography(
            await tauriApp.client.findElement('.editor-preview'),
          );
          return editorStyle.fontFamily.includes('Noto Nastaliq Urdu') &&
            editorStyle.fontFamily.includes('Noto Sans') &&
            editorStyle.fontSize === '20px' &&
            editorStyle.lineHeight === '1.9' &&
            previewPaneStyle.fontFamily.includes('Noto Nastaliq Urdu') &&
            previewPaneStyle.fontFamily.includes('Noto Sans') &&
            previewPaneStyle.fontSize === '20px' &&
            previewPaneStyle.lineHeight === '1.9'
            ? true
            : null;
        },
        { description: 'MarkdownEditor textarea & preview typography match saved FontSettings' },
      );
    };

    const readShellAndGridGeometry = async (w1Id: string, w2Id: string) => {
      const activeClient = tauriApp.client;
      const sidebar = await activeClient.findElement('.app-shell-sidebar');
      const workspace = await activeClient.findElement('.app-shell-workspace');
      const menu = await activeClient.findElement('.app-shell-menu');
      const actions = await activeClient.findElement('.app-shell-actions');
      const w1 = await activeClient.findElement(`[data-widget-id="${w1Id}"]`);
      const w2 = await activeClient.findElement(`[data-widget-id="${w2Id}"]`);

      return {
        sidebarRect: await activeClient.getViewportRect(sidebar),
        workspaceRect: await activeClient.getViewportRect(workspace),
        menuRect: await activeClient.getViewportRect(menu),
        actionsRect: await activeClient.getViewportRect(actions),
        w1Rect: await activeClient.getViewportRect(w1),
        w2Rect: await activeClient.getViewportRect(w2),
      };
    };

    // 1. Create an active Note with mixed Persian/Latin markdown and add two BentoGrid Widgets.
    await tauriApp.client.click(await tauriApp.client.findElement('button.note-view-new'));
    await tauriApp.client.waitFor(
      async () => {
        const notes = await tauriApp.invoke<Array<{ id: string }>>('list_notes');
        return notes.length === 1 ? notes[0].id : null;
      },
      { description: 'active Note created' },
    );

    const textarea = await tauriApp.client.findElement('.editor-textarea');
    await tauriApp.client.clear(textarea);
    await tauriApp.client.sendKeys(textarea, '# یادداشت فارسی\n\nسلام Hello دنیا ۱۲۳');

    await tauriApp.client.waitFor(
      async () => {
        const heading = await tauriApp.client.getText(
          await tauriApp.client.findElement('.editor-preview h1'),
        );
        return heading === 'یادداشت فارسی' ? true : null;
      },
      { description: 'active Note MarkdownDocument preview rendered' },
    );

    const addWidgetBtn = await tauriApp.client.findElement('.bento-add-control button');
    await tauriApp.client.click(addWidgetBtn);
    const widget1 = await tauriApp.client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 1 ? widgets[0] : null;
      },
      { description: 'first BentoGrid Widget added' },
    );

    await tauriApp.client.selectOptionByValue(
      await tauriApp.client.findElement('.bento-add-control select'),
      'callout',
    );
    await tauriApp.client.click(addWidgetBtn);
    const widget2 = await tauriApp.client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 2 ? widgets[1] : null;
      },
      { description: 'second BentoGrid Widget added' },
    );

    // Baseline LTR geometry + Gregorian timestamps before switching to Persian/RTL.
    const ltrGeometry = await readShellAndGridGeometry(widget1.id, widget2.id);
    expect(ltrGeometry.sidebarRect.x).toBeLessThan(ltrGeometry.workspaceRect.x);
    expect(ltrGeometry.menuRect.x).toBeLessThan(ltrGeometry.actionsRect.x);
    expect(ltrGeometry.w1Rect.x).toBeLessThan(ltrGeometry.w2Rect.x);

    await waitForNoteMetaDates('gregorian', 'Gregorian Latin dates on active Note metadata');

    // 2. Open Settings modal and update FontSettings (Persian family, Latin fallback, size, line height, RTL override).
    await tauriApp.client.click(await tauriApp.client.findElement('button.app-shell-settings'));
    const settingsDialog = await tauriApp.client.waitFor(
      async () => tauriApp.client.findElement('[role="dialog"]'),
      { description: 'Settings modal opened' },
    );

    const fontPanel = await tauriApp.client.findElementFrom(settingsDialog, '.font-settings-panel');
    const persianFamilySelect = await tauriApp.client.findElementFrom(
      fontPanel,
      '.font-pair-column:first-of-type select',
    );
    const latinFallbackSelect = await tauriApp.client.findElementFrom(
      fontPanel,
      '.font-pair-column:last-of-type select',
    );
    const rangeInputs = await tauriApp.client.findElements('.font-settings-panel input[type="range"]');
    expect(rangeInputs.length).toBeGreaterThanOrEqual(2);
    const sizeRange = rangeInputs[0];
    const lineHeightRange = rangeInputs[1];
    const rtlCheckbox = await tauriApp.client.findElementFrom(fontPanel, 'input[type="checkbox"]');

    await tauriApp.client.selectOptionByValue(persianFamilySelect, 'Noto Nastaliq Urdu');
    await tauriApp.client.selectOptionByValue(latinFallbackSelect, 'Noto Sans');
    await tauriApp.client.setInputValue(sizeRange, '20');
    await tauriApp.client.setInputValue(lineHeightRange, '1.9');
    if (await tauriApp.client.getProperty<boolean>(rtlCheckbox, 'checked')) {
      await tauriApp.client.click(rtlCheckbox);
    }

    // Live preview inside FontSettingsPanel updates immediately before saving.
    const fontPreview = await tauriApp.client.findElementFrom(fontPanel, '.font-preview');
    const previewStyle = await readTypography(fontPreview);
    expect(previewStyle.fontFamily).toContain('Noto Nastaliq Urdu');
    expect(previewStyle.fontFamily).toContain('Noto Sans');
    expect(previewStyle.fontSize).toBe('20px');
    expect(previewStyle.lineHeight).toBe('1.9');
    expect(previewStyle.direction).toBe('ltr');

    // Save FontSettings through TauriBridge and verify MarkdownEditor typography + settings.json on disk.
    await tauriApp.client.click(
      await tauriApp.client.findElementFrom(fontPanel, 'button.font-btn-primary'),
    );

    const savedFontDisk = await waitForPersistedSettings(
      (parsed) =>
        parsed.font_settings.family === 'Noto Nastaliq Urdu' &&
        parsed.font_settings.fallback_family === 'Noto Sans' &&
        parsed.font_settings.size === 20 &&
        Math.abs(parsed.font_settings.line_height - 1.9) < 0.01 &&
        parsed.font_settings.rtl_override === false,
      'global AppSettings persisted to settings.json with FontSettings',
    );
    expect(savedFontDisk.schema_version).toBe(1);

    await assertEditorTypography();

    // 3. Rapidly switch PersianLocalization: Language -> fa, Numerals -> arabic-indic, Calendar -> jalali.
    const localeSelects = await tauriApp.client.findElements('.settings-panel .settings-section select');
    expect(localeSelects).toHaveLength(3);
    const [languageSelect, numeralSelect, calendarSelect] = localeSelects;

    await tauriApp.client.selectOptionByValue(languageSelect, 'fa');
    await tauriApp.client.selectOptionByValue(numeralSelect, 'arabic-indic');
    await tauriApp.client.selectOptionByValue(calendarSelect, 'jalali');

    await tauriApp.client.waitFor(
      async () => {
        const rootAttrs = await readRootDirLang();
        return rootAttrs.dir === 'rtl' && rootAttrs.lang === 'fa' ? rootAttrs : null;
      },
      { description: 'root dir="rtl" and lang="fa" applied' },
    );

    // Verify Persian numerals in FontSettings value readouts and Settings previews.
    await tauriApp.client.waitFor(
      async () => {
        const valueReadouts = await tauriApp.client.findElements('.font-settings-panel .font-value');
        const readoutTexts = await Promise.all(
          valueReadouts.map((el) => tauriApp.client.getText(el)),
        );
        const settingsPreviews = await tauriApp.client.findElements('.settings-panel .settings-preview');
        const previewTexts = await Promise.all(
          settingsPreviews.map((el) => tauriApp.client.getText(el)),
        );

        const hasFontNumerals =
          readoutTexts.some((txt) => txt.includes('۲۰px')) &&
          readoutTexts.some((txt) => txt.includes('۱.۹'));
        const hasSettingsNumerals = previewTexts.some((txt) => txt.includes('۱۲۳۴۵۶۷۸۹۰'));
        const hasJalaliSample = previewTexts.some((txt) => txt.includes('۱۴۰۳-۰۱-۰۱'));
        return hasFontNumerals && hasSettingsNumerals && hasJalaliSample ? true : null;
      },
      { description: 'Persian numerals (۰-۹) in FontSettings readouts and Settings Jalali preview' },
    );

    // Verify rapid settings updates all landed in settings.json without clobbering FontSettings or LocaleSettings.
    await waitForPersistedSettings(
      (parsed) =>
        parsed.locale_settings.locale === 'fa' &&
        parsed.locale_settings.numeral_system === 'arabic-indic' &&
        parsed.locale_settings.calendar_system === 'jalali' &&
        parsed.font_settings.family === 'Noto Nastaliq Urdu',
      'rapid PersianLocalization + FontSettings persisted cleanly to settings.json',
    );

    // Close Settings modal and verify RTL mirroring, Persian strings, numerals, and Jalali Note timestamps.
    await tauriApp.client.click(await tauriApp.client.findElement('button.modal-close'));

    await tauriApp.client.waitFor(
      async () => {
        const title = await tauriApp.client.getText(
          await tauriApp.client.findElement('.app-shell-title'),
        );
        const bpText = await tauriApp.client.getText(
          await tauriApp.client.findElement(
            '.bento-breakpoint-control select option[value="desktop"]',
          ),
        );
        return title === 'کنارنویس' && bpText.includes('دسکتاپ (۱۲)') ? true : null;
      },
      { description: 'Persian AppShell title and ArabicIndic breakpoint numerals' },
    );
    await waitForNoteMetaDates('jalali', 'Jalali formatted Note timestamps in Persian numerals');

    // Verify logical layout mirroring of AppShell and BentoGrid in RTL.
    const rtlGeometry = await readShellAndGridGeometry(widget1.id, widget2.id);
    expect(rtlGeometry.sidebarRect.x).toBeGreaterThan(rtlGeometry.workspaceRect.x);
    expect(rtlGeometry.menuRect.x).toBeGreaterThan(rtlGeometry.actionsRect.x);
    expect(rtlGeometry.w1Rect.x).toBeGreaterThan(rtlGeometry.w2Rect.x);

    // Verify Rust RTLTextEngine shaping consistency for mixed Persian/Latin text with saved FontSettings.
    const shaped = await tauriApp.invoke<{
      runs: Array<{ direction: string; font_family: string }>;
    }>('shape_text', {
      request: {
        text: 'سلام Hello',
        font_family: savedFontDisk.font_settings.family,
        font_size: savedFontDisk.font_settings.size,
        font_weight: savedFontDisk.font_settings.weight,
        font_style: 'normal',
        fallback_families: [savedFontDisk.font_settings.fallback_family],
        rtl_override: savedFontDisk.font_settings.rtl_override,
        language: 'fa',
      },
    });
    expect(shaped.runs.some((r) => r.direction === 'rtl' && r.font_family === 'Noto Nastaliq Urdu')).toBe(
      true,
    );
    expect(shaped.runs.some((r) => r.direction === 'ltr' && r.font_family === 'Noto Sans')).toBe(
      true,
    );

    expect(await tauriApp.getRuntimeErrors()).toEqual([]);

    // 4. Relaunch compiled binary against the exact same isolated dataDir and verify full restoration.
    await tauriApp.relaunch();
    await tauriApp.waitForWorkspaceReady();
    const relaunchedClient = tauriApp.client;

    expect(await tauriApp.getRuntimeErrors()).toEqual([]);
    expect(await readRootDirLang()).toEqual({ dir: 'rtl', lang: 'fa' });
    expect(
      await relaunchedClient.getText(await relaunchedClient.findElement('.app-shell-title')),
    ).toBe('کنارنویس');

    await waitForNoteMetaDates('jalali', 'Jalali formatted Note timestamps restored after relaunch');

    const restoredRtlGeometry = await readShellAndGridGeometry(widget1.id, widget2.id);
    expect(restoredRtlGeometry.sidebarRect.x).toBeGreaterThan(restoredRtlGeometry.workspaceRect.x);
    expect(restoredRtlGeometry.w1Rect.x).toBeGreaterThan(restoredRtlGeometry.w2Rect.x);

    await assertEditorTypography();

    // Open Settings modal after relaunch and confirm all FontSettings & LocaleSettings controls restored.
    await relaunchedClient.click(await relaunchedClient.findElement('button.app-shell-settings'));
    await relaunchedClient.waitFor(
      async () => relaunchedClient.findElement('[role="dialog"]'),
      { description: 'Settings modal opened after relaunch' },
    );

    const restoredFontPanel = await relaunchedClient.findElement('.font-settings-panel');
    expect(
      await relaunchedClient.getProperty<string>(
        await relaunchedClient.findElementFrom(
          restoredFontPanel,
          '.font-pair-column:first-of-type select',
        ),
        'value',
      ),
    ).toBe('Noto Nastaliq Urdu');
    expect(
      await relaunchedClient.getProperty<string>(
        await relaunchedClient.findElementFrom(
          restoredFontPanel,
          '.font-pair-column:last-of-type select',
        ),
        'value',
      ),
    ).toBe('Noto Sans');
    expect(
      await relaunchedClient.getProperty<boolean>(
        await relaunchedClient.findElementFrom(restoredFontPanel, 'input[type="checkbox"]'),
        'checked',
      ),
    ).toBe(false);

    const restoredReadouts = await Promise.all(
      (await relaunchedClient.findElements('.font-settings-panel .font-value')).map((el) =>
        relaunchedClient.getText(el),
      ),
    );
    expect(restoredReadouts.some((txt) => txt.includes('۲۰px'))).toBe(true);
    expect(restoredReadouts.some((txt) => txt.includes('۱.۹'))).toBe(true);

    const restoredLocaleSelects = await relaunchedClient.findElements(
      '.settings-panel .settings-section select',
    );
    expect(await relaunchedClient.getProperty<string>(restoredLocaleSelects[0], 'value')).toBe('fa');
    expect(await relaunchedClient.getProperty<string>(restoredLocaleSelects[1], 'value')).toBe(
      'arabic-indic',
    );
    expect(await relaunchedClient.getProperty<string>(restoredLocaleSelects[2], 'value')).toBe(
      'jalali',
    );

    // 5. Round-trip toggle back to English / Latin / Gregorian and verify UI + disk state update cleanly.
    await relaunchedClient.selectOptionByValue(restoredLocaleSelects[0], 'en');
    await relaunchedClient.selectOptionByValue(restoredLocaleSelects[1], 'latin');
    await relaunchedClient.selectOptionByValue(restoredLocaleSelects[2], 'gregorian');

    await relaunchedClient.waitFor(
      async () => {
        const rootAttrs = await readRootDirLang();
        return rootAttrs.dir === 'ltr' && rootAttrs.lang === 'en' ? rootAttrs : null;
      },
      { description: 'round-trip reset to dir="ltr" and lang="en"' },
    );

    await relaunchedClient.waitFor(
      async () => {
        const readouts = await Promise.all(
          (await relaunchedClient.findElements('.font-settings-panel .font-value')).map((el) =>
            relaunchedClient.getText(el),
          ),
        );
        return readouts.some((txt) => txt.includes('20px')) &&
          readouts.some((txt) => txt.includes('1.9'))
          ? true
          : null;
      },
      { description: 'Latin numerals restored in FontSettings readouts' },
    );

    await relaunchedClient.click(await relaunchedClient.findElement('button.modal-close'));
    expect(
      await relaunchedClient.getText(await relaunchedClient.findElement('.app-shell-title')),
    ).toBe('KenarNevis');

    await waitForNoteMetaDates('gregorian', 'Gregorian Latin dates restored in Note metadata');

    const roundTripLtrGeometry = await readShellAndGridGeometry(widget1.id, widget2.id);
    expect(roundTripLtrGeometry.sidebarRect.x).toBeLessThan(roundTripLtrGeometry.workspaceRect.x);
    expect(roundTripLtrGeometry.w1Rect.x).toBeLessThan(roundTripLtrGeometry.w2Rect.x);

    await waitForPersistedSettings(
      (parsed) =>
        parsed.locale_settings.locale === 'en' &&
        parsed.locale_settings.numeral_system === 'latin' &&
        parsed.locale_settings.calendar_system === 'gregorian',
      'round-trip English/Latin/Gregorian persisted to settings.json',
    );

    expect(await tauriApp.getRuntimeErrors()).toEqual([]);
  });
});
