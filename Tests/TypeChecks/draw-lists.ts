/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />

// Static type-check fixture verifying CouchDrawList and CanvasRenderingContext2D draw-list extensions.
function verifyDrawListTypes(ctx: CanvasRenderingContext2D): void {
  ctx.beginDrawList();
  ctx.fillStyle = '#0f172a';
  ctx.fillRect(0, 0, 320, 180);
  ctx.font = 'bold 24px ui-rounded, system-ui';
  ctx.fillText('HUD', 16, 36);
  const list: CouchDrawList | null = ctx.endDrawList();

  if (list !== null) {
    const count: number = list.commandCount;
    const isDisposed: boolean = list.disposed;
    void count;
    void isDisposed;

    ctx.drawList(list);
    ctx.drawList(list, 24);
    ctx.drawList(list, 24, 16);
    list.dispose();
  }
}

void verifyDrawListTypes;

export {};
