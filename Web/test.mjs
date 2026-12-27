// What the shared browser test (BBCGameKit/Web/test.mjs) needs to know about this game.
export default {
  // How far the miner must have walked, in the game's units.
  stepRight: 50, stickRight: 60,
  // F8 offers only KEYS and JOYSTICK.
  mouse: false,
  // A trapped monster, for Space to drop.
  beforeFiring: 'webGame.game.test_set(2, 0); webGame.step(1 / 60)',
  // Each of these must make a number smaller: name, key, which number, and what to do first.
  numberKeys: [['1 digs, and is not F1', 'Digit1', '1', 8, 'webGame.game.test_set(5, 1)'], ['2 fills, and does not pause', 'Digit2', '2', 9]],
  // Before the last life is lost, so that the game asks for initials.
  goodScore: 'webGame.game.test_set(0, 6000); webGame.game.test_set(1, 0)',
  // Every frame of the forty minutes: up and down ladders, monsters to drop one floor and three, and later and later levels.
  keepGoing: `if (g.test_state(4) === 1) {
    if (i % 200 === 60) { g.game_key(i % 400 === 60 ? 126 : 125, 1, 0); }
    if (i % 200 === 140) { g.game_key(126, 0, 0); g.game_key(125, 0, 0); }
    if (i % 700 === 300) g.test_set(i % 1400 === 300 ? 2 : 4, 0);
    if (i % 5000 === 2500) g.test_set(3, 1 + (i / 5000 | 0) % 32);
    if (i % 9000 === 8000) { g.test_set(0, 9000); g.test_set(1, 0); }
  }`,
};
