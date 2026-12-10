export interface ShowcaseDemoItem {
  gameId: string
  title: string
  src: string
  alt: string
  desc: string
  link: string
}

export const SHOWCASE_DEMOS: ShowcaseDemoItem[] = [
  {
    gameId: 'CouchPoker',
    title: 'Card Night',
    src: '/images/card-night.webp',
    alt: 'Card Night poker table on the TV screen',
    desc: "Texas Hold'em, Blackjack, and Gin Rummy on one table. Everyone keeps their cards private on their phone and holds to peek.",
    link: '/showcase/card-night',
  },
  {
    gameId: 'Tsumiki',
    title: 'Tsumiki',
    src: '/images/tsumiki.webp',
    alt: 'Tsumiki block-stacker on the TV screen',
    desc: 'Modern and classic block-stacking for one or two players, with reactive pentatonic music, Focus Mode, and frame-exact 60 Hz classic rules.',
    link: '/showcase/tsumiki',
  },
  {
    gameId: 'CouchWords',
    title: 'CouchWords',
    src: '/images/couch-words.webp',
    alt: 'CouchWords crossword board on the TV screen',
    desc: 'A crossword-style word game on the TV for one to four players. Play solo with the Siri Remote, or join by phone and keep your tiles private.',
    link: '/showcase/couch-words',
  },
  {
    gameId: 'CouchSudoku',
    title: 'CouchSudoku',
    src: '/images/couch-sudoku.webp',
    alt: 'CouchSudoku cooperative puzzle board on the TV screen',
    desc: "Co-op Sudoku for one to four players. Everyone works the same board from their own phone, with pencil notes and hints when you're stuck.",
    link: '/showcase/couch-sudoku',
  },
  {
    gameId: 'CouchShowcase',
    title: 'CouchShowcase',
    src: '/images/couch-showcase.webp',
    alt: 'CouchShowcase feature tour on the TV screen',
    desc: 'A four-page tour of what CouchKit can do: drawing effects, phone controllers, built-in sound, and a frame-rate test for real Apple TV hardware.',
    link: '/showcase/couch-showcase',
  },
]
