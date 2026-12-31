
extension Room3DView {
    static func tmpShot(plan: KitchenPlan, eye: P2, high: Double, target: P2, low: Float, fov: CGFloat) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let holder = Coordinator()
        rebuild(holder, plan, nil)
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.93, alpha: 1)
        scene.rootNode.addChildNode(holder.world)
        let camera = SCNCamera()
        camera.zNear = 0.05; camera.zFar = 100; camera.fieldOfView = fov
        let node = SCNNode()
        node.camera = camera
        node.position = SCNVector3(Float(eye.x / 1000), Float(high), Float(eye.y / 1000))
        node.look(at: SCNVector3(Float(target.x / 1000), low, Float(target.y / 1000)))
        scene.rootNode.addChildNode(node)
        let r = SCNRenderer(device: device, options: nil)
        r.scene = scene; r.pointOfView = node; r.autoenablesDefaultLighting = true
        return r.snapshot(atTime: 0, with: CGSize(width: 1280, height: 960), antialiasingMode: .multisampling4X)
    }
}
