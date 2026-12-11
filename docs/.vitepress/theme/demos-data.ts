export interface ShowcaseDemoItem {
  gameId: string
  title: string
  src: string
  videoMp4?: string
  videoWebm?: string
  alt: string
  posterAlt?: string
  phoneHighlight: string
  previewKind: 'living-room' | 'captured'
  desc: string
  link: string
}

export const SHOWCASE_DEMOS: ShowcaseDemoItem[] = [
  {
    gameId: 'CouchPoker',
    title: 'Card Night',
    src: '/images/card-night.webp',
    videoMp4: '/media/card-night.mp4',
    alt: 'Card Night on the TV screen beside a phone holding private hole cards and betting controls',
    posterAlt: 'Card Night poker table on the TV screen beside a phone peeking at private hole cards',
    phoneHighlight: 'Hold-to-peek cards',
    previewKind: 'captured',
    desc: "Texas Hold'em, Blackjack, and Gin Rummy on one table. Everyone keeps their cards private on their phone and holds to peek.",
    link: '/showcase/card-night',
  },
  {
    gameId: 'Tsumiki',
    title: 'Tsumiki',
    src: '/images/tsumiki.webp',
    videoMp4: '/media/tsumiki.mp4',
    alt: 'Tsumiki on the TV screen beside a landscape phone controller with an 8-way D-pad and drop buttons',
    posterAlt: 'Tsumiki block-stacker on the TV screen beside a phone controller with an 8-way D-pad, Hold, Drop, and rotate buttons',
    phoneHighlight: '8-way D-pad',
    previewKind: 'captured',
    desc: 'Modern and classic block-stacking for one or two players, with reactive pentatonic music, Focus Mode, and frame-exact 60 Hz classic rules.',
    link: '/showcase/tsumiki',
  },
  {
    gameId: 'CouchWords',
    title: 'CouchWords',
    src: '/images/couch-words.webp',
    videoMp4: '/media/couch-words.mp4',
    alt: 'CouchWords mid-game crossword board on the TV screen beside a phone showing a private tile rack and zoomable board',
    posterAlt: 'CouchWords crossword board on the TV screen beside a phone controller with a wooden tile rack',
    phoneHighlight: 'Private tile rack',
    previewKind: 'captured',
    desc: 'A crossword-style word game on the TV for one to four players. Play solo with the Siri Remote, or join by phone and keep your tiles private.',
    link: '/showcase/couch-words',
  },
  {
    gameId: 'CouchSudoku',
    title: 'CouchSudoku',
    src: '/images/couch-sudoku.webp',
    videoMp4: '/media/couch-sudoku.mp4',
    alt: 'CouchSudoku cooperative 9x9 board on the TV screen beside a phone keypad with remaining digit counts',
    posterAlt: 'CouchSudoku puzzle board on the TV screen beside a phone controller with a 1-9 keypad and notes toggle',
    phoneHighlight: 'Co-op keypad & notes',
    previewKind: 'captured',
    desc: "Co-op Sudoku for one to four players. Everyone works the same board from their own phone, with pencil notes and hints when you're stuck.",
    link: '/showcase/couch-sudoku',
  },
  {
    gameId: 'CouchShowcase',
    title: 'CouchShowcase',
    src: '/images/couch-showcase.webp',
    videoMp4: '/media/couch-showcase.mp4',
    alt: 'CouchShowcase Pads tab on the TV screen switching live phone controller layouts',
    posterAlt: 'CouchShowcase Pads switcher on the TV screen beside a phone controller',
    phoneHighlight: 'Live pad switcher',
    previewKind: 'captured',
    desc: 'A four-page tour of what CouchKit can do: drawing effects, phone controllers, built-in sound, and a frame-rate test for real Apple TV hardware.',
    link: '/showcase/couch-showcase',
  },
]

export function getShowcaseDemo(gameId: string): ShowcaseDemoItem {
  const found = SHOWCASE_DEMOS.find((d) => d.gameId === gameId)
  if (!found) {
    throw new Error(`Unknown showcase demo: ${gameId}`)
  }
  return found
}
