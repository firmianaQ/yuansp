export const repo = 'https://github.com/firmianaQ/yuansp';
const paths = {
  github:'M12 2a10 10 0 0 0-3.16 19.49c.5.09.68-.22.68-.48v-1.86c-2.78.61-3.37-1.18-3.37-1.18-.45-1.16-1.11-1.47-1.11-1.47-.91-.62.07-.61.07-.61 1 .07 1.53 1.03 1.53 1.03.9 1.53 2.35 1.09 2.92.83.09-.65.35-1.09.64-1.34-2.22-.25-4.55-1.11-4.55-4.95 0-1.1.39-2 .99-2.7-.1-.25-.43-1.27.1-2.65 0 0 .84-.27 2.75 1.03a9.55 9.55 0 0 1 5.02 0c1.91-1.3 2.75-1.03 2.75-1.03.53 1.38.2 2.4.1 2.65.61.7.99 1.6.99 2.7 0 3.85-2.34 4.69-4.56 4.94.36.31.68.92.68 1.86V21c0 .26.18.58.69.48A10 10 0 0 0 12 2Z',
  moon:'M21 13A9 9 0 0 1 11 3a9 9 0 1 0 10 10Z', sun:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1.5 1.5m13 13L20 20M4 20l1.5-1.5m13-13L20 4',
  menu:'M3 6h18M3 12h18M3 18h18', close:'M5 5l14 14M5 19 19 5',
  download:'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',arrow:'M4 12h16m-6-6 6 6-6 6',
  folder:'M3 6a2 2 0 0 1 2-2h5l3 3h6a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2ZM3 10h18',
  cast:'M3 9V5h18v14h-7M3 13a6 6 0 0 1 6 6M3 16a3 3 0 0 1 3 3M3 19h.1',
  layers:'M2 7l10-5 10 5-10 5ZM2 12l10 5 10-5M2 17l10 5 10-5',
  left:'m15 5-7 7 7 7',right:'m9 5 7 7-7 7',
  expand:'M3 9V3h6m6 0h6v6M3 15v6h6m6 0h6v-6',
  desktop:'M2 4h20v13H2zM12 17v4m-5 0h10',phone:'M7 2h10q1 0 1 2v16q0 2-1 2H7q-1 0-1-2V4q0-2 1-2ZM11 18h2',
  book:'M12 5q-4-3-10-1v15q6-2 10 1 4-3 10-1V4q-6-2-10 1v15',
};
export function icon(name: keyof typeof paths) {
  return `<svg width="21" height="21" viewBox="0 0 24 24" aria-hidden="true" fill="${name==='github'?'currentColor':'none'}" stroke="currentColor" stroke-width="${name==='github'?0:1.8}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
}
