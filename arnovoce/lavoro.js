// Converte la voce in testo dentro il telefono, senza bloccare la pagina.
import { pipeline, env } from 'https://cdn.jsdelivr.net/npm/@huggingface/transformers@4.4.0/dist/transformers.min.js';

env.allowLocalModels = false;
const base = new URL('./motore/', import.meta.url).href;
env.useWasmCache = false;                 // ci pensa già sw.js
env.backends.onnx.wasm.wasmPaths = {
  mjs: base + 'ort-wasm-simd-threaded.mjs',
  wasm: base + 'ort-wasm-simd-threaded.wasm',
};
env.backends.onnx.wasm.numThreads = 1;

let pronto = null, caricato = '';

self.onmessage = async ({ data }) => {
  const { id, audio, modello } = data;
  try {
    if (caricato !== modello) {
      const file = {};
      pronto = await pipeline('automatic-speech-recognition', modello, {
        dtype: 'q8', device: 'wasm',
        progress_callback: p => {
          if (p.status !== 'progress' || !p.total) return;
          file[p.file] = [p.loaded, p.total];
          const v = Object.values(file);
          self.postMessage({ id, tipo: 'scarico', fatto: v.reduce((a, x) => a + x[0], 0), totale: v.reduce((a, x) => a + x[1], 0) });
        },
      });
      caricato = modello;
    }
    self.postMessage({ id, tipo: 'converto' });
    const lungo = audio.length > 30 * 16000;
    const r = await pronto(audio, { language: 'italian', task: 'transcribe', ...(lungo ? { chunk_length_s: 30, stride_length_s: 5 } : {}) });
    self.postMessage({ id, tipo: 'fatto', testo: r.text });
  } catch (e) {
    self.postMessage({ id, tipo: 'errore', messaggio: String(e && e.message || e) });
  }
};
