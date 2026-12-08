// Textos de la interfaz: inglés por defecto; castellano si se elige en Ajustes → General → Idioma (como Strings.swift).
// El idioma se fija al arrancar (setLanguage) desde los ajustes guardados.
let spanish = false

export const T = {
  get es(): boolean { return spanish },
  s(en: string, es: string): string { return spanish ? es : en },
}

export function setLanguage(lang: 'es' | 'en' | string | undefined): void { spanish = lang === 'es' }
