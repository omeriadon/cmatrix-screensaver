//
//  cmatrix.swift
//  cmatrix
//
//  Created by Adon Omeri on 18/10/25.
//

import AppKit
import Foundation
import ScreenSaver

@objc(cmatrixScreensaver) public class cmatrixScreensaver: ScreenSaverView {
	override public var isOpaque: Bool {
		true
	}

	// MARK: - Configuration Properties

	private var matrixColor: NSColor = .init(
		calibratedRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0
	) // Green
	private var speed: Double = 1.0 // Base speed multiplier
	private var isAsynchronous: Bool = true // Whether streaks move at different speeds
	private var showDebugOverlay: Bool = true // Toggle to show/hide debug overlay
	private var configWindow: NSWindow?
	private var didSetup: Bool = false

	// UserDefaults keys
	private let colorRedKey = "matrixColorRed"
	private let colorGreenKey = "matrixColorGreen"
	private let colorBlueKey = "matrixColorBlue"
	private let speedKey = "matrixSpeed"
	private let asyncKey = "matrixAsync"

	// MARK: - Grid Properties

	private var columns: Int = 0
	private var rows: Int = 0
	private var cellWidth: CGFloat = 0
	private var cellHeight: CGFloat = 0
	private var font: NSFont!

	// MARK: - Character Set

	private let characterSet: [Character] = {
		var chars: [Character] = []
		// A-Z
		chars += (65 ... 90).compactMap { Character(UnicodeScalar($0)) }
		// a-z
		chars += (97 ... 122).compactMap { Character(UnicodeScalar($0)) }
		// 0-9
		chars += (48 ... 57).compactMap { Character(UnicodeScalar($0)) }
		// Special characters
		let specials = "!@#$%^&*()_+-=[]{}|;':\"<>?/~`.,\\"
		if specials.isEmpty {
			// Fallback punctuation if escaping breaks the specials literal
			chars += Array("+-*/=<>!?")
		} else {
			chars += Array(specials)
		}
		// Absolute fallback to ensure we always have characters
		if chars.isEmpty {
			chars = Array("01")
		}
		return chars
	}()

	// MARK: - Grid State

	private var grid: [[GridCell]] = []
	private var streaks: [Streak] = []
	private var frameCounter: Int = 0

	@objc override public class func backingStoreType() -> NSWindow.BackingStoreType {
		.buffered
	}

	@objc override public class func performGammaFade() -> Bool {
		true
	}

	// MARK: - Initialization

	override public init?(frame: NSRect, isPreview: Bool) {
		super.init(frame: frame, isPreview: isPreview)
		wantsLayer = true
		layer?.isOpaque = true
		layer?.backgroundColor = NSColor.black.cgColor
		updateContentsScale()
		animationTimeInterval = 1.0 / 30.0 // 30 FPS
		// Defer setup until startAnimation
	}

	public required init?(coder: NSCoder) {
		super.init(coder: coder)
		wantsLayer = true
		layer?.isOpaque = true
		layer?.backgroundColor = NSColor.black.cgColor
		updateContentsScale()
		animationTimeInterval = 1.0 / 30.0 // 30 FPS
		// Defer setup until startAnimation
	}

	private func setup() {
		// Load settings from UserDefaults
		loadSettings()

		// Use a monospaced font
		font = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)

		calculateGrid()
		initializeGrid()

		// Set animation timing
		animationTimeInterval = 1.0 / 30.0 // 30 FPS

		// Force an initial redraw to avoid a black frame before the timer ticks
		setNeedsDisplay(bounds)
		didSetup = true
	}

	private func updateContentsScale() {
		let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
		layer?.contentsScale = scale
	}

	private func loadSettings() {
		let moduleName =
			Bundle(for: type(of: self)).bundleIdentifier
				?? (Bundle.main.bundleIdentifier ?? "cmatrix")
		let defaults =
			ScreenSaverDefaults(forModuleWithName: moduleName) ?? ScreenSaverDefaults()

		// Load color
		let red = CGFloat(defaults.double(forKey: colorRedKey))
		let green = CGFloat(defaults.double(forKey: colorGreenKey))
		let blue = CGFloat(defaults.double(forKey: colorBlueKey))

		// If all are 0, use default green
		if red == 0, green == 0, blue == 0 {
			matrixColor = NSColor(calibratedRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0)
		} else {
			matrixColor = NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1.0)
		}

		// Load speed (default 1.0)
		let savedSpeed = defaults.double(forKey: speedKey)
		speed = savedSpeed > 0 ? savedSpeed : 1.0

		// Load async setting (default true)
		defaults.register(defaults: [asyncKey: true])
		isAsynchronous = defaults.bool(forKey: asyncKey)
	}

	private func calculateGrid() {
		// Calculate cell dimensions based on font
		let attributes: [NSAttributedString.Key: Any] = [.font: font!]
		let charSize = ("M" as NSString).size(withAttributes: attributes)

		cellWidth = max(1, ceil(charSize.width))
		cellHeight = max(1, ceil(max(charSize.height, 1) * 1.2)) // Add some line spacing

		// Fallbacks if metrics are invalid
		if !cellWidth.isFinite || cellWidth <= 0 {
			cellWidth = 12
		}
		if !cellHeight.isFinite || cellHeight <= 0 {
			cellHeight = 20
		}

		// Calculate grid dimensions
		columns = max(1, Int(bounds.width / max(cellWidth, 1)))
		rows = max(1, Int(bounds.height / max(cellHeight, 1)))
	}

	private func initializeGrid() {
		grid = []
		for _ in 0 ..< rows {
			var row: [GridCell] = []
			for _ in 0 ..< columns {
				row.append(GridCell())
			}
			grid.append(row)
		}

		// Reset streaks when grid is (re)initialized to avoid OOB after resize
		streaks = []
		// Initialize some random streaks
		let initialStreakCount = max(1, columns / 3)
		for _ in 0 ..< initialStreakCount {
			if let newStreak = createRandomStreak() {
				streaks.append(newStreak)
			}
		}
		// Also spawn a few on-screen streaks immediately to avoid an initial blank screen
		let immediateCount = min(3, max(1, columns / 6))
		for i in 0 ..< immediateCount {
			let col = (i * max(1, columns / max(1, immediateCount))) % max(1, columns)
			let startRow = Double(Int.random(in: 0 ..< max(1, rows / 2)))
			let length = Int.random(in: 8 ... 20)
			let sSpeed = isAsynchronous ? speed * Double.random(in: 0.8 ... 1.2) : speed
			let s = Streak(column: col, headRow: startRow, length: length, speed: sSpeed)
			streaks.append(s)
		}
	}

	// MARK: - Frame Updates

	@objc override public func draw(_ rect: NSRect) {
		// Lazy setup in case startAnimation hasn't run yet
		if !didSetup {
			setup()
		}
		// Fill background
		NSColor.black.setFill()
		rect.fill()

		// Draw each cell
		for row in 0 ..< rows {
			for col in 0 ..< columns {
				let cell = grid[row][col]
				if let character = cell.character, cell.brightness > 0 {
					drawCharacter(
						character,
						at: col,
						row: row,
						brightness: cell.brightness
					)
				}
			}
		}

		// Debug overlay to confirm draw() is called and show grid info
		if showDebugOverlay {
			let padding: CGFloat = 8
			let debugString =
				"frame=\(frameCounter)\nsize=\(Int(bounds.width))x\(Int(bounds.height))\ngrid=\(columns)x\(rows)\nstreaks=\(streaks.count)"
			let attrs: [NSAttributedString.Key: Any] = [
				.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .bold),
				.foregroundColor: NSColor.white,
			]
			let textSize = (debugString as NSString).size(withAttributes: attrs)
			let bgRect = NSRect(
				x: 10, y: 10, width: textSize.width + padding * 2,
				height: textSize.height + padding * 2
			)
			NSColor(calibratedWhite: 0.0, alpha: 0.6).setFill()
			bgRect.fill()
			(debugString as NSString).draw(
				at: NSPoint(x: bgRect.minX + padding, y: bgRect.minY + padding),
				withAttributes: attrs
			)

			// Bold watermark to confirm drawing surface
			let testAttrs: [NSAttributedString.Key: Any] = [
				.font: NSFont.monospacedSystemFont(ofSize: 48, weight: .heavy),
				.foregroundColor: NSColor(calibratedRed: 1.0, green: 0.2, blue: 0.2, alpha: 0.35),
			]
			("TEST" as NSString).draw(
				at: NSPoint(x: bounds.midX - 80, y: bounds.midY - 24), withAttributes: testAttrs
			)
		}
	}

	@objc override public func animateOneFrame() {
		// Lazy setup in case startAnimation hasn't run yet
		if !didSetup {
			setup()
		}
		frameCounter += 1

		// Update streaks
		updateStreaks()

		// Update grid based on streaks
		updateGrid()

		// Randomly spawn new streaks
		spawnNewStreaks()

		// Request redraw
		setNeedsDisplay(bounds)
	}

	@objc override public func startAnimation() {
		super.startAnimation()
		updateContentsScale()
		setup()
		setNeedsDisplay(bounds)
	}

	@objc override public func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		updateContentsScale()
		if !didSetup {
			setup()
		}
		setNeedsDisplay(bounds)
	}

	@objc override public func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		updateContentsScale()
		setNeedsDisplay(bounds)
	}

	/// Explicitly ensure AppKit uses draw() path, not updateLayer()
	@objc override public var wantsUpdateLayer: Bool {
		false
	}

	@objc override public func updateLayer() {
		// If AppKit calls updateLayer(), just mark for display to route through draw()
		setNeedsDisplay(bounds)
	}

	@objc override public func stopAnimation() {
		super.stopAnimation()
		streaks = []
		grid = []
	}

	// MARK: - Streak Management

	private func createRandomStreak() -> Streak? {
		guard columns > 0 else { return nil }

		let column = Int.random(in: 0 ..< columns)
		let length = Int.random(in: 5 ... 25)
		let startRow = Double.random(in: -20.0 ... -5.0) // Start above screen

		var streakSpeed = speed
		if isAsynchronous {
			// Vary speed by ±40%
			streakSpeed *= Double.random(in: 0.6 ... 1.4)
		}

		return Streak(
			column: column,
			headRow: startRow,
			length: length,
			speed: streakSpeed
		)
	}

	private func updateStreaks() {
		// Move streaks down
		for i in 0 ..< streaks.count {
			streaks[i].headRow += streaks[i].speed
		}

		// Remove streaks that are completely off screen
		streaks.removeAll { streak in
			let tailRow = Int(streak.headRow) - streak.length
			return tailRow > rows + 5
		}
	}

	private func spawnNewStreaks() {
		// Spawn new streaks randomly
		// Aim to keep about 1/3 of columns active on average
		let targetActiveColumns = columns / 3
		let currentActiveColumns = Set(streaks.map(\.column)).count

		if currentActiveColumns < targetActiveColumns, Double.random(in: 0 ... 1) < 0.1 {
			if let newStreak = createRandomStreak() {
				streaks.append(newStreak)
			}
		}
	}

	// MARK: - Grid Update

	private func updateGrid() {
		// First, age all cells and fade out old ones
		for row in 0 ..< rows {
			for col in 0 ..< columns {
				grid[row][col].age()
			}
		}

		// Update cells based on active streaks
		for streakIndex in 0 ..< streaks.count {
			var streak = streaks[streakIndex]

			let headRow = Int(streak.headRow)
			let tailRow = headRow - streak.length + 1

			// Update cells within the streak (guard range and column)
			let startRow = max(0, tailRow)
			let endRow = min(rows - 1, headRow)
			let col = streak.column
			if startRow <= endRow, col >= 0, col < columns {
				for row in startRow ... endRow {
					// Get or generate character for this row
					if streak.charactersWritten[row] == nil {
						streak.charactersWritten[row] = characterSet.randomElement()!
					}

					let character = streak.charactersWritten[row]!

					// Calculate brightness
					// Head is brightest, fades towards tail
					let distanceFromHead = headRow - row
					var brightness: CGFloat = 1.0

					if distanceFromHead == 0 {
						// Head - brightest
						brightness = 1.0
					} else if distanceFromHead < 3 {
						// Very close to head - still quite bright
						brightness = 0.7
					} else {
						// Body - dimmer
						brightness = 0.4
					}

					grid[row][streak.column].character = character
					grid[row][streak.column].brightness = brightness
					grid[row][streak.column].lastUpdated = frameCounter
				}
			}

			// Clear cells that the streak has passed
			if tailRow > 0, tailRow - 1 < rows, streak.column >= 0, streak.column < columns {
				let upTo = min(tailRow, rows)
				for row in 0 ..< upTo {
					if grid[row][streak.column].lastUpdated != frameCounter {
						grid[row][streak.column].clear()
					}
				}
			}

			// Update the streak in the array
			streaks[streakIndex] = streak
		}

		// Clear cells that haven't been updated by any streak recently
		for row in 0 ..< rows {
			for col in 0 ..< columns {
				if frameCounter - grid[row][col].lastUpdated > 120 { // Keep characters for ~4 seconds
					grid[row][col].clear()
				}
			}
		}
	}

	// MARK: - Drawing

	private func drawCharacter(
		_ character: Character, at column: Int, row: Int, brightness: CGFloat
	) {
		let x = CGFloat(column) * cellWidth
		let y = bounds.height - CGFloat(row + 1) * cellHeight // Flip coordinate system

		let rect = NSRect(x: x, y: y, width: cellWidth, height: cellHeight)

		// Adjust color based on brightness
		var color = matrixColor
		if brightness < 1.0 {
			color = matrixColor.withAlphaComponent(brightness)
		} else {
			color = NSColor(calibratedRed: 0.8, green: 1.0, blue: 0.8, alpha: 1.0)
		}

		let attributes: [NSAttributedString.Key: Any] = [
			.font: font!,
			.foregroundColor: color,
		]

		let string = String(character) as NSString
		let size = string.size(withAttributes: attributes)
		let drawX = rect.origin.x + (rect.width - size.width) * 0.5
		let drawY = rect.origin.y + (rect.height - size.height) * 0.5
		string.draw(at: NSPoint(x: round(drawX), y: round(drawY)), withAttributes: attributes)
	}

	// MARK: - Lifecycle

	@objc override public func resize(withOldSuperviewSize oldSize: NSSize) {
		super.resize(withOldSuperviewSize: oldSize)

		// Recalculate grid if size changed significantly
		let oldColumns = columns
		let oldRows = rows

		calculateGrid()

		if columns != oldColumns || rows != oldRows {
			initializeGrid()
		}
	}

	// MARK: - Configuration Sheet

	@objc override public var hasConfigureSheet: Bool {
		true
	}

	@objc override public var configureSheet: NSWindow? {
		if let win = configWindow {
			return win
		}

		// Create configuration window programmatically
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 400, height: 250),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		window.title = "Matrix Screensaver Options"
		window.center()

		// Create content view
		let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 250))

		// Color label
		let colorLabel = NSTextField(labelWithString: "Matrix Color:")
		colorLabel.frame = NSRect(x: 20, y: 190, width: 100, height: 20)
		contentView.addSubview(colorLabel)

		// Color well
		let colorWell = NSColorWell(frame: NSRect(x: 130, y: 185, width: 100, height: 30))
		colorWell.color = matrixColor
		colorWell.target = self
		colorWell.action = #selector(colorChanged(_:))
		contentView.addSubview(colorWell)

		// Speed label
		let speedLabel = NSTextField(labelWithString: "Speed:")
		speedLabel.frame = NSRect(x: 20, y: 140, width: 100, height: 20)
		contentView.addSubview(speedLabel)

		// Speed slider
		let speedSlider = NSSlider(frame: NSRect(x: 130, y: 135, width: 150, height: 25))
		speedSlider.minValue = 0.2
		speedSlider.maxValue = 3.0
		speedSlider.doubleValue = speed
		speedSlider.target = self
		speedSlider.action = #selector(speedChanged(_:))
		contentView.addSubview(speedSlider)

		// Speed value label
		let speedValueLabel = NSTextField(labelWithString: String(format: "%.1fx", speed))
		speedValueLabel.frame = NSRect(x: 290, y: 140, width: 60, height: 20)
		speedValueLabel.tag = 999 // Tag to find it later
		contentView.addSubview(speedValueLabel)

		// Async checkbox
		let asyncCheckbox = NSButton(
			checkboxWithTitle: "Asynchronous Movement", target: self,
			action: #selector(asyncChanged(_:))
		)
		asyncCheckbox.frame = NSRect(x: 130, y: 95, width: 250, height: 20)
		asyncCheckbox.state = isAsynchronous ? .on : .off
		contentView.addSubview(asyncCheckbox)

		// OK button
		let okButton = NSButton(frame: NSRect(x: 310, y: 20, width: 70, height: 30))
		okButton.title = "OK"
		okButton.bezelStyle = .rounded
		okButton.target = self
		okButton.action = #selector(okClicked(_:))
		okButton.keyEquivalent = "\r"
		contentView.addSubview(okButton)

		// Cancel button
		let cancelButton = NSButton(frame: NSRect(x: 230, y: 20, width: 70, height: 30))
		cancelButton.title = "Cancel"
		cancelButton.bezelStyle = .rounded
		cancelButton.target = self
		cancelButton.action = #selector(cancelClicked(_:))
		cancelButton.keyEquivalent = "\u{1b}" // ESC key
		contentView.addSubview(cancelButton)

		window.contentView = contentView

		configWindow = window
		return window
	}

	@objc private func colorChanged(_ sender: NSColorWell) {
		matrixColor = sender.color
	}

	@objc private func speedChanged(_ sender: NSSlider) {
		speed = sender.doubleValue

		// Update the speed label
		if let window = sender.window,
		   let speedLabel = window.contentView?.viewWithTag(999) as? NSTextField
		{
			speedLabel.stringValue = String(format: "%.1fx", speed)
		}
	}

	@objc private func asyncChanged(_ sender: NSButton) {
		isAsynchronous = sender.state == .on
	}

	@objc private func okClicked(_ sender: Any) {
		saveSettings()

		if let button = sender as? NSButton,
		   let window = button.window
		{
			window.sheetParent?.endSheet(window)
			window.orderOut(nil)
			configWindow = nil
		}
	}

	@objc private func cancelClicked(_ sender: Any) {
		loadSettings() // Revert changes

		if let button = sender as? NSButton,
		   let window = button.window
		{
			window.sheetParent?.endSheet(window)
			window.orderOut(nil)
			configWindow = nil
		}
	}

	private func saveSettings() {
		let moduleName =
			Bundle(for: type(of: self)).bundleIdentifier
				?? (Bundle.main.bundleIdentifier ?? "cmatrix")
		let defaults =
			ScreenSaverDefaults(forModuleWithName: moduleName) ?? ScreenSaverDefaults()

		// Save color components
		defaults.set(Double(matrixColor.redComponent), forKey: colorRedKey)
		defaults.set(Double(matrixColor.greenComponent), forKey: colorGreenKey)
		defaults.set(Double(matrixColor.blueComponent), forKey: colorBlueKey)

		// Save speed
		defaults.set(speed, forKey: speedKey)

		// Save async setting
		defaults.set(isAsynchronous, forKey: asyncKey)

		defaults.synchronize()
	}
}

// MARK: - Supporting Types

struct GridCell {
	var character: Character?
	var brightness: CGFloat = 0.0
	var lastUpdated: Int = 0

	mutating func clear() {
		character = nil
		brightness = 0.0
	}

	mutating func age() {
		// Optionally fade over time
		if brightness > 0 {
			brightness = max(0, brightness - 0.01)
		}
	}
}

struct Streak {
	let column: Int
	var headRow: Double
	let length: Int
	let speed: Double
	var charactersWritten: [Int: Character] = [:]
	let id = UUID()
}
