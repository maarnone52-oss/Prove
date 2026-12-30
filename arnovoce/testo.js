// Funzioni sul testo, separate per poterle provare da sole.

/** Toglie le frasi che Whisper inventa quando sente solo silenzio o rumore. */
export function pulisci(t) {
  return (t || '')
    .replace(/\[[^\]]*\]|\([^)]*(?:musica|applausi|silenzio)[^)]*\)/gi, ' ')
    .replace(/(?:sottotitoli|sottotitolazione|traduzione)[^.!?]*(?:amara|qtss|a cura di|creati)[^!?]*?(?:\.org|qtss|$)/gi, ' ')
    .replace(/\s+/g, ' ').trim()
    .replace(/^[^\p{L}\p{N}]+$/u, '');          // solo puntini: nessuna parola
}

/** Vero se nell'audio non c'è praticamente suono. */
export function eSilenzio(campioni, freq = 16000) {
  const passo = Math.round(freq / 20);
  let massimo = 0;
  for (let i = 0; i < campioni.length; i += passo) {
    let s = 0; const fine = Math.min(i + passo, campioni.length);
    for (let j = i; j < fine; j++) s += campioni[j] * campioni[j];
    massimo = Math.max(massimo, Math.sqrt(s / (fine - i)));
  }
  return massimo < 0.002;
}

export function nomeMemo(m) {
  const t = (m.titolo.testo || '').trim().replace(/[.\s]+$/, '');
  if (t) return t;
  return 'Memo del ' + new Date(m.titolo.data).toLocaleString('it-IT', { day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' });
}

export function comeTesto(m) {
  return [nomeMemo(m), '', ...m.punti.map((v, i) => `${i + 1}. ${v.testo || '(solo audio)'}`)].join('\n');
}

export function tempo(s) {
  s = Math.max(0, Math.floor(s || 0));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
