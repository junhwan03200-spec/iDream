override func didMoveToWindow() {
    super.didMoveToWindow()
    isMultipleTouchEnabled = true
    gestureRecognizers?.forEach { $0.isEnabled = false }
}

override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
}

override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
}

override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
}

override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let all = event?.allTouches { NativeTouchController.shared.handleTouches(all, in: self) }
}
