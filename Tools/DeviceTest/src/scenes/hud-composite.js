// The 2D HUD composited over a WebGL frame, captured from the screen: translucent panels, strokes and arcs over
// a lit 3D shape. Catches premultiplied-alpha, ordering and scaling mistakes in the HUD composite.
export default {
  frames: 3,
  setup({ THREE, renderer, hud, width, height }) {
    renderer.setClearColor(0x203040, 1);
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(45, width / height, 0.1, 50);
    camera.position.set(0, 0, 6);
    const knot = new THREE.Mesh(new THREE.TorusKnotGeometry(1.2, 0.4, 128, 16), new THREE.MeshStandardMaterial({ color: 0xd08040, roughness: 0.4 }));
    knot.rotation.set(0.4, 0.8, 0);
    const sun = new THREE.DirectionalLight(0xffffff, 3);
    sun.position.set(3, 4, 5);
    scene.add(knot, sun, new THREE.AmbientLight(0x6070a0, 0.8));
    const drawHud = () => {
      hud.clearRect(0, 0, 1280, 720);
      hud.fillStyle = 'rgba(0, 0, 0, 0.55)';
      hud.fillRect(40, 40, 360, 160);
      hud.fillStyle = 'rgba(255, 220, 80, 0.9)';
      hud.fillRect(60, 60, 240, 24);
      hud.fillStyle = 'rgba(80, 200, 255, 0.5)';
      hud.fillRect(60, 100, 320, 80);
      hud.strokeStyle = '#ffffff';
      hud.lineWidth = 6;
      hud.strokeRect(880, 480, 340, 180);
      hud.beginPath();
      hud.arc(1050, 570, 60, 0, Math.PI * 1.5);
      hud.strokeStyle = 'rgba(255, 80, 120, 0.8)';
      hud.lineWidth = 14;
      hud.stroke();
      const g = hud.createLinearGradient(440, 0, 840, 0);
      g.addColorStop(0, 'rgba(255, 255, 255, 0)');
      g.addColorStop(1, 'rgba(255, 255, 255, 0.85)');
      hud.fillStyle = g;
      hud.fillRect(440, 620, 400, 40);
    };
    return {
      render() {
        drawHud();
        renderer.render(scene, camera);
      },
    };
  },
};
