// Build-time Three.js scene. No browser or JS execution on the phone.
// Install three@0.188.0 alongside a copy of this script, then run from the repo root.
import { OrthographicCamera, Vector3, CatmullRomCurve3 } from 'three'
import { mkdirSync, writeFileSync } from 'node:fs'

const frames = 24, strands = 28, columns = 65
const camera = new OrthographicCamera(-2, 2, 1, -1, 0.1, 20)
camera.position.set(0, 0, 6)
const asset = 'Pulse/Assets.xcassets/FroopCurrent.dataset'
mkdirSync(asset, {recursive: true})
const mesh = Buffer.alloc(frames * strands * columns * 2)
let cursor = 0
for (let frame = 0; frame < frames; frame++) {
  const phase = 2 * Math.PI * frame / frames
  camera.position.y = 1.6 * Math.sin(phase)
  camera.lookAt(0, 0, 0)
  camera.updateMatrixWorld()
  for (let line = 0; line < strands; line++) {
    const v = line / (strands - 1) - 0.5
    const controls = Array.from({length: 13}, (_, i) => {
      const x = i / 3 - 2
      const twist = x * 2.8 + 0.66 * Math.cos(phase) + v * 1.2
      const y = 0.18 * Math.sin(3.1 * x + 0.78 * Math.sin(phase)) + 0.09 * Math.cos(x * 4 - phase)
      return new Vector3(x, y + v * 0.74 * Math.cos(twist), v * 0.86 * Math.sin(twist))
    })
    const curve = new CatmullRomCurve3(controls, false, 'catmullrom')
    for (const point of curve.getPoints(columns - 1)) {
      const y = point.project(camera).y
      mesh.writeInt16LE(Math.round(32767 * y), cursor)
      cursor += 2
    }
  }
}
writeFileSync(asset + '/current.bin', mesh)
writeFileSync(asset + '/Contents.json', JSON.stringify({
  data: [{filename: 'current.bin', idiom: 'universal'}], info: {author: 'xcode', version: 1}
}, null, 2) + '\n')
