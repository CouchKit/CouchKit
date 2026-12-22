/// <reference path="../../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

interface Player {
  name: string;
  score: number;
}

type Phase =
  | 'lobby'
  | 'play';

const phase = 'play' as Phase;
const players: Player[] = [{ name: 'Ada', score: 40 }];

function total<T extends { score: number }>(items: readonly T[], bonus: number = 2): number {
  return items.reduce((sum: number, item: T): number => sum + item.score, bonus);
}

var pluginResult = `${phase}:${total<Player>(players)}`;
var pluginErrorLine = new Error('line probe').line; // Keep on line 21.
