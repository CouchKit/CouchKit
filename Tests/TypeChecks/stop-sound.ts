CouchKit.stopSound();
CouchKit.stopSound(undefined);
CouchKit.stopSound(null);
CouchKit.stopSound('dice');
// @ts-expect-error Only strings and nullish values are valid.
CouchKit.stopSound(42);
