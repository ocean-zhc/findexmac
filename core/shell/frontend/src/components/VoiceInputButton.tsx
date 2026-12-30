import { Loader2, Mic, MicOff } from 'lucide-react'
import { useCallback, useEffect, useRef, useState } from 'react'
import { toast } from '@/components/liquid-glass/glass-toast'
import { useI18n } from '@/i18n'
import { appApi, isMacHost, isTauriRuntime } from '@/lib/tauri'
import type { AsrStatusInfo, VoiceLanguage } from '@/lib/types'

interface VoiceInputButtonProps {
  onTranscript: (text: string, isFinal: boolean) => void
  onActiveChange?: (listening: boolean) => void
  size?: 'sm' | 'md'
  showLangToggle?: boolean
}

export function VoiceInputButton({
  onTranscript,
  onActiveChange,
  size = 'md',
  showLangToggle = true,
}: VoiceInputButtonProps) {
  const { lang: uiLang, t } = useI18n()
  const [asr, setAsr] = useState<AsrStatusInfo>({
    state: 'needed',
    ready: false,
    bytes: 0,
    total: 76_464_220,
    voiceLanguage: uiLang === 'zh-Hans' ? 'zh' : 'en',
  })
  const [listening, setListening] = useState(false)
  const [level, setLevel] = useState(0)
  const pendingStartRef = useRef(false)
  const activeRef = useRef(false)
  const onTranscriptRef = useRef(onTranscript)
  const onActiveChangeRef = useRef(onActiveChange)
  const voiceLangRef = useRef<VoiceLanguage>(uiLang === 'zh-Hans' ? 'zh' : 'en')

  onTranscriptRef.current = onTranscript
  onActiveChangeRef.current = onActiveChange

  const voiceLang: VoiceLanguage = asr.voiceLanguage ?? (uiLang === 'zh-Hans' ? 'zh' : 'en')
  voiceLangRef.current = voiceLang

  useEffect(() => {
    if (!isTauriRuntime() || !isMacHost()) return
    let alive = true
    appApi
      .asrStatus()
      .then((status) => {
        if (alive) setAsr(status)
      })
      .catch(() => {})

    let unlistenModel: (() => void) | null = null
    let unlistenVoice: (() => void) | null = null

    appApi
      .onAsrModelState((payload) => {
        if (!alive) return
        setAsr((prev) => ({
          ...prev,
          ...payload,
          ready: payload.ready ?? (payload.state === 'ready' ? true : prev.ready),
        }))
        if (payload.state === 'ready' && pendingStartRef.current) {
          pendingStartRef.current = false
          toast.success(t('Speech model ready'))
          appApi.voiceStart(voiceLangRef.current).catch((err) => toast.error(String(err)))
        } else if (payload.state === 'failed') {
          pendingStartRef.current = false
          toast.error(payload.message || t('Speech model download failed'))
        }
      })
      .then((fn) => {
        if (alive) unlistenModel = fn
        else fn()
      })

    appApi
      .onVoiceEvent((ev) => {
        if (!alive) return
        if (ev.event === 'state') {
          const isNowListening = ev.state === 'listening'
          activeRef.current = isNowListening
          setListening(isNowListening)
          if (!isNowListening) setLevel(0)
          onActiveChangeRef.current?.(isNowListening)
        } else if (ev.event === 'transcript' && typeof ev.text === 'string') {
          onTranscriptRef.current(ev.text, Boolean(ev.final))
        } else if (ev.event === 'level' && typeof ev.rms === 'number') {
          setLevel(ev.rms)
        } else if (ev.event === 'error') {
          activeRef.current = false
          setListening(false)
          setLevel(0)
          onActiveChangeRef.current?.(false)
          if (ev.code === 'permission_denied') {
            toast.error(t('Microphone access denied. Enable it in System Settings → Privacy & Security → Microphone.'))
          } else if (ev.code === 'models_missing') {
            setAsr((prev) => ({ ...prev, state: 'needed', ready: false }))
            pendingStartRef.current = true
            appApi.downloadAsrModels().catch((err) => toast.error(String(err)))
          } else {
            toast.error(ev.message || t('Voice input failed'))
          }
        }
      })
      .then((fn) => {
        if (alive) unlistenVoice = fn
        else fn()
      })

    return () => {
      alive = false
      if (unlistenModel) unlistenModel()
      if (unlistenVoice) unlistenVoice()
      if (activeRef.current) {
        appApi.voiceStop().catch(() => {})
      }
    }
  }, [t])

  const handleToggle = useCallback(async () => {
    if (!isMacHost()) return
    if (listening) {
      appApi.voiceStop().catch(() => {})
      return
    }
    if (asr.state === 'downloading' || asr.state === 'checking') {
      pendingStartRef.current = !pendingStartRef.current
      return
    }
    if (!asr.ready) {
      pendingStartRef.current = true
      toast.info(t('Downloading TinyASR speech models (~76 MB)…'))
      setAsr((prev) => ({ ...prev, state: 'checking' }))
      try {
        await appApi.downloadAsrModels()
      } catch (err) {
        pendingStartRef.current = false
        toast.error(String(err))
      }
      return
    }
    try {
      await appApi.voiceStart(voiceLangRef.current)
    } catch (err) {
      toast.error(String(err))
    }
  }, [asr.ready, asr.state, listening, t])

  const handleLangToggle = useCallback(async () => {
    const next: VoiceLanguage = voiceLang === 'zh' ? 'en' : 'zh'
    setAsr((prev) => ({ ...prev, voiceLanguage: next }))
    try {
      await appApi.setVoiceLanguage(next)
      if (listening) {
        await appApi.voiceStop()
        await appApi.voiceStart(next)
      }
    } catch (err) {
      toast.error(String(err))
    }
  }, [listening, voiceLang])

  if (!isMacHost()) return null

  const downloading = asr.state === 'downloading' || asr.state === 'checking'
  const pct =
    asr.total && asr.total > 0
      ? Math.max(0, Math.min(100, Math.floor((100 * (asr.bytes ?? 0)) / asr.total)))
      : 0

  const btnSize = size === 'sm' ? 'size-8 rounded-xl' : 'size-10 rounded-2xl'

  return (
    <div className="flex shrink-0 items-center gap-1">
      {showLangToggle && (
        <button
          type="button"
          onClick={handleLangToggle}
          title={t('Switch voice recognition language')}
          aria-label={t('Switch voice recognition language')}
          className="h-7 cursor-pointer rounded-lg border border-black/[0.07] bg-white/45 px-1.5 text-[10.5px] font-semibold text-neutral-700 backdrop-blur-md transition-colors hover:bg-white/75 dark:border-white/[0.14] dark:bg-white/[0.08] dark:text-white/80 dark:hover:bg-white/[0.15]"
        >
          {voiceLang === 'zh' ? '中' : 'EN'}
        </button>
      )}
      <button
        type="button"
        onClick={handleToggle}
        aria-pressed={listening}
        title={
          listening
            ? t('Stop voice search')
            : downloading
              ? t('Downloading speech model · %lld%%', pct)
              : asr.ready
                ? t('Voice search (TinyASR offline)')
                : t('Download speech model and start voice search (~76 MB)')
        }
        aria-label={listening ? t('Stop voice search') : t('Voice search')}
        style={
          listening
            ? {
                boxShadow: `0 0 0 ${Math.round(2 + level * 6)}px rgba(239, 68, 68, ${0.18 + level * 0.25})`,
              }
            : undefined
        }
        className={`grid shrink-0 cursor-pointer place-items-center border backdrop-blur-md transition-[background-color,transform,color,box-shadow] duration-150 focus-visible:ring-2 focus-visible:ring-[#007aff]/60 active:scale-[0.96] ${btnSize} ${
          listening
            ? 'border-red-500/45 bg-red-500/18 text-red-600 dark:border-red-400/50 dark:bg-red-500/25 dark:text-red-200'
            : downloading
              ? 'border-[#007aff]/30 bg-[#007aff]/12 text-[#0066e0] dark:border-sky-400/35 dark:bg-sky-400/16 dark:text-sky-200'
              : 'border-black/[0.07] bg-white/50 text-neutral-700 hover:bg-white/75 dark:border-white/[0.14] dark:bg-white/[0.08] dark:text-white/80 dark:hover:bg-white/[0.15]'
        }`}
      >
        {downloading ? (
          <Loader2 className="size-4 animate-spin" />
        ) : listening ? (
          <MicOff className="size-4" />
        ) : (
          <Mic className="size-4" />
        )}
      </button>
    </div>
  )
}
