//! Optional offline speech recognition (Telegram TinyASR) integration for the macOS Tauri shell:
//! - On-demand download/status via `findex-engine asr-status` and `findex-engine download-asr`.
//! - Live microphone voice input via `findex-engine voice-service` (JSONL stdin/stdout).

use crate::helper::Launch;
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::{AppHandle, Emitter};

static VOICE_GEN: AtomicU64 = AtomicU64::new(1);

struct RunningVoice {
    child: Child,
    stdin: ChildStdin,
    gen: u64,
}

#[derive(Default)]
pub struct VoiceService {
    running: Arc<Mutex<Option<RunningVoice>>>,
}

impl VoiceService {
    pub fn start(&self, app: &AppHandle, launch: &Launch, lang: &str) -> Result<(), String> {
        let mut guard = self.running.lock().unwrap();
        let needs_spawn = match guard.as_mut() {
            Some(proc) => !matches!(proc.child.try_wait(), Ok(None)),
            None => true,
        };
        if needs_spawn {
            *guard = Some(Self::spawn(app.clone(), launch, self.running.clone())?);
        }
        let proc = guard.as_mut().unwrap();
        let req = json!({ "op": "start", "lang": lang });
        if let Err(err) = writeln!(proc.stdin, "{req}").and_then(|_| proc.stdin.flush()) {
            *guard = None;
            return Err(format!("voice service unavailable: {err}"));
        }
        Ok(())
    }

    pub fn stop_listening(&self) -> Result<(), String> {
        let mut guard = self.running.lock().unwrap();
        if let Some(proc) = guard.as_mut() {
            if matches!(proc.child.try_wait(), Ok(None)) {
                let req = json!({ "op": "stop" });
                let _ = writeln!(proc.stdin, "{req}").and_then(|_| proc.stdin.flush());
            } else {
                *guard = None;
            }
        }
        Ok(())
    }

    pub fn shutdown(&self) {
        if let Some(mut proc) = self.running.lock().unwrap().take() {
            let _ = writeln!(proc.stdin, "{{\"op\":\"quit\"}}").and_then(|_| proc.stdin.flush());
            drop(proc.stdin);
            for _ in 0..20 {
                if matches!(proc.child.try_wait(), Ok(Some(_))) {
                    return;
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            let _ = proc.child.kill();
            let _ = proc.child.wait();
        }
    }

    fn spawn(
        app: AppHandle,
        launch: &Launch,
        slot: Arc<Mutex<Option<RunningVoice>>>,
    ) -> Result<RunningVoice, String> {
        let mut command = Command::new(&launch.program);
        command
            .args(&launch.args)
            .envs(launch.env.iter().map(|(k, v)| (k, v)))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let mut child = command
            .spawn()
            .map_err(|e| format!("can't start {}: {e}", launch.program.display()))?;
        let stdin = child.stdin.take().ok_or("no stdin")?;
        let stdout = child.stdout.take().ok_or("no stdout")?;
        let gen = VOICE_GEN.fetch_add(1, Ordering::Relaxed);
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                if let Ok(event) = serde_json::from_str::<Value>(&line) {
                    let _ = app.emit("voice-event", event);
                }
            }
            let mut guard = slot.lock().unwrap();
            if guard.as_ref().is_some_and(|p| p.gen == gen) {
                if let Some(mut p) = guard.take() {
                    let _ = p.child.wait();
                }
            }
            drop(guard);
            let _ = app.emit("voice-event", json!({ "event": "state", "state": "stopped" }));
        });
        Ok(RunningVoice { child, stdin, gen })
    }
}

/// Queries `findex-engine asr-status` synchronously on a blocking thread.
pub fn query_asr_status(program: &std::path::Path, env: &[(String, String)], models_dir: Option<&std::path::Path>) -> Value {
    let mut cmd = Command::new(program);
    cmd.arg("asr-status");
    if let Some(dir) = models_dir {
        cmd.arg("--to").arg(dir);
    }
    cmd.envs(env.iter().map(|(k, v)| (k, v)))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    match cmd.output() {
        Ok(out) if out.status.success() => {
            serde_json::from_slice::<Value>(&out.stdout).unwrap_or_else(|_| json!({ "ready": false, "total_bytes": 76464220 }))
        }
        _ => json!({ "ready": false, "total_bytes": 76464220 }),
    }
}
