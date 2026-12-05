import { useEffect, useState } from 'react'
import { useI18n } from './i18n/context'
import MarkdownEditor from './components/editor/MarkdownEditor'
import BentoGrid from './components/bento-grid/BentoGrid'
import AppShell from './components/shell/AppShell'
import { initializeEventListeners, listen, addWidget, moveWidget, resizeWidget, removeWidget, saveGridLayout, loadGridLayout } from './api/tauri'
import type { Widget, GridCoordinates, GridLayout } from './types/ipc'
import './App.css'

function App() {
  const { t } = useI18n()
  const [isTauri, setIsTauri] = useState(false)
  const [frontendReady, setFrontendReady] = useState(false)
  const [widgets, setWidgets] = useState<Widget[]>([])
  const GRID_NOTE_ID = 'kenar-nevis-grid'
  const addNoteWidget = () => {
    addWidget({
      note_id: GRID_NOTE_ID,
      widget_type: 'note',
      breakpoint: 'desktop',
      coordinates: { row_start: 1, col_start: 1, row_span: 2, col_span: 4 },
      fragment_id: undefined,
    }).then(widget => {
      setWidgets(prev => [...prev, widget])
    }).catch(err => {
      console.error('add widget failed', err)
    })
  }
  useEffect(() => {
    let mounted = true
    async function initGrid() {
      await initializeEventListeners()
      setIsTauri(!!window.__TAURI__)
      setFrontendReady(true)

      // Load persisted grid state for this note
      const saved = await loadGridLayout({ note_id: GRID_NOTE_ID, breakpoint: 'desktop' })
      if (saved && saved.length) {
        setWidgets(saved.map((wc) => ({
          id: wc.widget_id,
          note_id: GRID_NOTE_ID,
          widget_type: wc.widget_type,
          coordinates: wc.coordinates,
          fragment_id: wc.fragment_id ?? undefined,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        })))
      }

      const unsubscribe: (() => void)[] = []
      unsubscribe.push(listen('widget_added', (widget: Widget) => {
        if (mounted) setWidgets(prev => [...prev, widget])
      }))
      unsubscribe.push(listen('widget_moved', (payload: { widget_id: string; coordinates: GridCoordinates }) => {
        if (mounted)
          setWidgets(prev => prev.map(w =>
            w.id === payload.widget_id ? { ...w, coordinates: payload.coordinates } : w,
          ))
      }))
      unsubscribe.push(listen('widget_resized', (payload: { widget_id: string; coordinates: GridCoordinates }) => {
        if (mounted)
          setWidgets(prev => prev.map(w =>
            w.id === payload.widget_id ? { ...w, coordinates: payload.coordinates } : w,
          ))
      }))
      unsubscribe.push(listen('widget_removed', (id: string) => {
        if (mounted) setWidgets(prev => prev.filter(w => w.id !== id))
      }))
      unsubscribe.push(listen('grid_layout_changed', (layout: GridLayout) => {
        if (mounted) setWidgets(layout.widgets)
      }))

      return () => {
        mounted = false
        unsubscribe.forEach(u => u())
      }
    }
    initGrid()
  }, [])

  return (
    <AppShell>
      <div className="app-main">
        <BentoGrid
          widgets={widgets}
          onAdd={addNoteWidget}
          onRemove={id => {
            removeWidget({ widget_id: id }).catch(err => console.error('remove widget failed', err))
            setWidgets(prev => prev.filter(w => w.id !== id))
          }}
          onMove={(id, coordinates) => {
            moveWidget({
              widget_id: id,
              breakpoint: 'desktop',
              coordinates,
            }).catch(err => console.error('move widget failed', err))
            saveGridLayout({
              note_id: GRID_NOTE_ID,
              breakpoint: 'desktop',
              widgets: widgets.map(w => ({
                widget_id: w.id,
                widget_type: w.widget_type,
                coordinates: w.coordinates,
                fragment_id: w.fragment_id ?? null,
              })),
            }).catch(err => console.error('save grid failed', err))
          }}
          onResize={(id, coordinates) => {
            resizeWidget({
              widget_id: id,
              breakpoint: 'desktop',
              coordinates,
            }).catch(err => console.error('resize widget failed', err))
            saveGridLayout({
              note_id: GRID_NOTE_ID,
              breakpoint: 'desktop',
              widgets: widgets.map(w => ({
                widget_id: w.id,
                widget_type: w.widget_type,
                coordinates: w.coordinates,
                fragment_id: w.fragment_id ?? null,
              })),
            }).catch(err => console.error('save grid failed', err))
          }}
        />
        <MarkdownEditor />

        <div className="status-card">
          <h2>{t('status-title') || 'Project Status'}</h2>
          <div className="status-grid">
            <div className={`status-item ${isTauri ? 'success' : 'pending'}`}>
              <span className="status-label">{t('status-tauri-backend')}</span>
              <span className="status-value">{isTauri ? t('status-connected') : t('status-not-detected')}</span>
            </div>
            <div className={`status-item ${frontendReady ? 'success' : 'pending'}`}>
              <span className="status-label">{t('status-frontend')}</span>
              <span className="status-value">{frontendReady ? t('status-ready') : t('status-loading')}</span>
            </div>
            <div className="status-item pending">
              <span className="status-label">{t('status-markdown-parser')}</span>
              <span className="status-value">{t('status-not-implemented')}</span>
            </div>
            <div className="status-item pending">
              <span className="status-label">{t('status-font-shaping')}</span>
              <span className="status-value">{t('status-not-implemented')}</span>
            </div>
            <div className="status-item pending">
              <span className="status-label">{t('status-bento-grid')}</span>
              <span className="status-value">{t('status-not-implemented')}</span>
            </div>
            <div className="status-item pending">
              <span className="status-label">{t('status-rtl-layout')}</span>
              <span className="status-value">{t('status-pending')}</span>
            </div>
          </div>
        </div>
      </div>
    </AppShell>
  )
}

export default App
