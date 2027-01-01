extends RefCounted
## The settings each kind of part carries, shown in the Config tool and
## written into save files. Settings are stored now and take effect once the
## Spawn milestone gives the parts their behaviour.
##
## A setting is a dictionary with: id, name, kind, default, and for
##   "number": unit, min, max, step
##   "choice": options (a list of strings)
##   "flag", "color" and "text" need nothing more.

const MaterialLibrary = preload("res://scripts/material_library.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

static var _table: Dictionary = {}


static func _number(id: String, title: String, unit: String, initial: float,
		low: float, high: float, step: float) -> Dictionary:
	return {"id": id, "name": title, "kind": "number", "unit": unit,
		"default": initial, "min": low, "max": high, "step": step}


static func _flag(id: String, title: String, initial: bool) -> Dictionary:
	return {"id": id, "name": title, "kind": "flag", "default": initial}


static func _choice(id: String, title: String, options: Array) -> Dictionary:
	return {"id": id, "name": title, "kind": "choice", "options": options, "default": options[0]}


static func _color(id: String, title: String, initial: Color) -> Dictionary:
	return {"id": id, "name": title, "kind": "color", "default": initial}


static func _text(id: String, title: String, initial: String) -> Dictionary:
	return {"id": id, "name": title, "kind": "text", "default": initial}


static func _build_table() -> void:
	var idle_linear := ["Hold position", "Return to starting length"]
	var idle_angular := ["Return to default angle", "Hold position"]

	# --- Mechanical ---
	_table["motor"] = [
		_number("max_torque", "Max torque", "N·m", 100.0, 0.0, 1000000.0, 1.0),
		_number("max_speed", "Max speed", "RPM", 600.0, 0.0, 100000.0, 1.0),
		_number("acceleration", "Acceleration", "RPM/s", 600.0, 0.0, 1000000.0, 1.0),
		_choice("when_idle", "With no input", ["Hold still", "Spin freely"]),
		_choice("speed_input", "Speed input sets", ["Target speed", "Torque (a throttle)"]),
	]
	var servo := [
		_number("default_angle", "Default angle", "°", 0.0, -180.0, 180.0, 1.0),
		_number("positive_angle", "Positive target", "°", 90.0, -180.0, 180.0, 1.0),
		_number("negative_angle", "Negative target", "°", -90.0, -180.0, 180.0, 1.0),
		_number("speed", "Speed", "°/s", 90.0, 0.0, 10000.0, 1.0),
		_number("easing", "Easing", "°/s²", 360.0, 0.0, 100000.0, 1.0),
		_number("max_torque", "Max torque", "N·m", 100.0, 0.0, 1000000.0, 1.0),
		_choice("when_idle", "With no input", idle_angular),
		_flag("control_surface", "Control surface (no joint)", false),
		_number("drag_x", "Air drag outline it stands for, along X", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_y", "Air drag outline it stands for, along Y", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_z", "Air drag outline it stands for, along Z", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_at_x", "Where that outline is: X", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_y", "Where that outline is: Y", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_z", "Where that outline is: Z", "blocks", 0.0, -1000.0, 1000.0, 0.005),
	]
	_table["servo"] = servo
	# The sweep actuator: a servo strong enough to swing a fighter's wing
	# against the air at speed, slow by default.
	_table["sweep_actuator"] = [
		_number("default_angle", "Default angle", "°", 0.0, -180.0, 180.0, 1.0),
		_number("positive_angle", "Positive target", "°", 45.0, -180.0, 180.0, 1.0),
		_number("negative_angle", "Negative target", "°", -15.0, -180.0, 180.0, 1.0),
		_number("speed", "Speed", "°/s", 12.0, 0.0, 10000.0, 1.0),
		_number("easing", "Easing", "°/s²", 30.0, 0.0, 100000.0, 1.0),
		_number("max_torque", "Max torque", "N·m", 50000000.0, 0.0, 1000000000.0, 1000.0),
		_choice("when_idle", "With no input", idle_angular),
		_flag("control_surface", "Control surface (no joint)", false),
		_number("drag_x", "Air drag outline it stands for, along X", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_y", "Air drag outline it stands for, along Y", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_z", "Air drag outline it stands for, along Z", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_at_x", "Where that outline is: X", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_y", "Where that outline is: Y", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_z", "Where that outline is: Z", "blocks", 0.0, -1000.0, 1000.0, 0.005),
	]
	_table["door_hinge_servo"] = servo
	_table["hinge"] = [
		_flag("limited", "Use angle limits", false),
		_number("min_angle", "Lowest angle", "°", -90.0, -180.0, 180.0, 1.0),
		_number("max_angle", "Highest angle", "°", 90.0, -180.0, 180.0, 1.0),
		_number("friction", "Friction torque", "N·m", 0.0, 0.0, 100000.0, 0.1),
	]
	_table["ball_joint"] = [
		_flag("limited", "Use angle limit", false),
		_number("max_angle", "Largest tilt", "°", 45.0, 0.0, 180.0, 1.0),
		_flag("carries_rotation", "Carries rotation through", false),
	]
	_table["bearing"] = [
		_number("friction", "Friction torque", "N·m", 0.0, 0.0, 100000.0, 0.1),
	]
	_table["piston"] = [
		_number("current_length", "Current length", "blocks", 0.0, 0.0, 64.0, 0.005),
		_number("target_length", "Target length", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("max_length", "Longest reach", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("speed", "Speed", "m/s", 0.5, 0.0, 1000.0, 0.01),
		_number("easing", "Easing speed", "m/s²", 2.0, 0.0, 10000.0, 0.01),
		_number("max_force", "Max force", "N", 1000.0, 0.0, 100000000.0, 1.0),
		_choice("when_idle", "With no input", idle_linear),
		_flag("sensor_mode", "Sensor mode (outputs pressure)", false),
	]
	_table["solenoid"] = [
		_number("stroke", "Stroke", "blocks", 0.5, 0.0, 16.0, 0.005),
		_number("force", "Force", "N", 500.0, 0.0, 100000000.0, 1.0),
	]
	_table["spring"] = [
		_number("rest_length", "Rest length", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("stiffness", "Stiffness", "N/m", 1000.0, 0.0, 100000000.0, 1.0),
		_number("damping", "Damping", "N·s/m", 10.0, 0.0, 1000000.0, 0.1),
	]
	_table["gear"] = [_number("teeth", "Teeth", "", 12.0, 4.0, 400.0, 1.0)]
	_table["bevel_gear"] = [_number("teeth", "Teeth", "", 12.0, 4.0, 400.0, 1.0)]
	_table["rack"] = [_number("teeth_per_block", "Teeth per block", "", 5.0, 1.0, 100.0, 1.0)]
	_table["crankshaft"] = [
		_number("throw_radius", "Throw radius", "blocks", 0.35, 0.005, 16.0, 0.005),
		_number("rod_length", "Rod length", "blocks", 1.5, 0.005, 64.0, 0.005),
	]
	_table["clutch"] = [
		_number("max_torque", "Max torque", "N·m", 200.0, 0.0, 1000000.0, 1.0),
		_flag("engaged", "Engaged with no input", true),
	]
	_table["brake"] = [_number("max_torque", "Max torque", "N·m", 200.0, 0.0, 1000000.0, 1.0)]
	# A control-moment gyro: it turns its body to the pitch and roll asked
	# for, with nothing to push against (spawner.gd, _run_gyros).
	_table["gyro"] = [
		_number("max_torque", "Max torque", "N·m", 10000.0, 0.0, 10000000000.0, 1.0),
		_number("stiffness", "Stiffness", "N·m per °", 1000.0, 0.0, 10000000000.0, 1.0),
		_number("damping", "Damping", "N·m per °/s", 1000.0, 0.0, 10000000000.0, 1.0),
	]
	_table["wheel"] = [
		_flag("free_spinning", "Spins freely on its own hub", true),
		_number("friction", "Hub friction torque", "N·m", 0.0, 0.0, 100000.0, 0.1),
	]
	# Build 81: the wheel block. The wheel, then its hub motor (and brake),
	# its spring, its steering (a servo's settings) and its retraction.
	_table["wheel_block"] = [
		_number("wheel_x", "Wheel centre X", "blocks", 0.0, -64.0, 64.0, 0.005),
		_number("wheel_y", "Wheel centre Y", "blocks", -3.0, -64.0, 64.0, 0.005),
		_number("wheel_z", "Wheel centre Z", "blocks", 0.0, -64.0, 64.0, 0.005),
		_number("diameter", "Wheel diameter", "blocks", 2.6, 0.05, 64.0, 0.005),
		_number("width", "Wheel width", "blocks", 1.2, 0.05, 64.0, 0.005),
		_text("tyre_material", "Tyre material", "rubber"),
		_color("tyre_color", "Tyre colour", Color(0.08, 0.08, 0.08)),
		_number("tyre_grip", "Tyre grip (0: the tyre material's)", "", 0.0, 0.0, 10.0, 0.001),
		_number("mass", "Mass (wheel, hub and suspension)", "kg", 40.0, 0.1, 100000.0, 0.1),
		_number("wheel_mass", "Of it the wheel's own (0: 60%)", "kg", 0.0, 0.0, 100000.0, 0.1),
		_number("hub_friction", "Hub friction torque", "N·m", 0.0, 0.0, 100000.0, 0.1),
		_number("max_torque", "Motor max torque (also the brake)", "N·m", 0.0, 0.0, 1000000.0, 1.0),
		_number("max_speed", "Motor max speed", "RPM", 600.0, 0.0, 100000.0, 1.0),
		_number("acceleration", "Motor acceleration", "RPM/s", 600.0, 0.0, 1000000.0, 1.0),
		_choice("when_idle", "Motor with no input", ["Spin freely", "Hold still"]),
		_choice("speed_input", "Speed input sets", ["Target speed", "Torque (a throttle)"]),
		_number("spring_length", "Spring length as built", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("rest_length", "Spring rest length", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("stiffness", "Spring stiffness", "N/m", 50000.0, 0.0, 100000000.0, 1.0),
		_number("damping", "Spring damping", "N·s/m", 2500.0, 0.0, 1000000.0, 0.1),
		_number("travel_up", "Travel up to the bump stop", "blocks", 1.0, 0.0, 64.0, 0.005),
		_number("travel_down", "Travel down", "blocks", 1.0, 0.0, 64.0, 0.005),
		_flag("steers", "Steers", false),
		_number("default_angle", "Steering default angle", "°", 0.0, -180.0, 180.0, 1.0),
		_number("positive_angle", "Steering positive target", "°", 30.0, -180.0, 180.0, 1.0),
		_number("negative_angle", "Steering negative target", "°", -30.0, -180.0, 180.0, 1.0),
		_number("speed", "Steering speed", "°/s", 240.0, 0.0, 10000.0, 1.0),
		_number("easing", "Steering easing", "°/s²", 3000.0, 0.0, 100000.0, 1.0),
		_choice("steer_idle", "Steering with no input", ["Return to default angle", "Hold position"]),
		_flag("steer_reverse", "Steers the other way (about -Y)", false),
		_number("pivot_x", "Steering pivot X (from the part's middle)", "blocks", 0.0, -64.0, 64.0, 0.005),
		_number("pivot_z", "Steering pivot Z (from the part's middle)", "blocks", 0.0, -64.0, 64.0, 0.005),
		_number("retract_up", "Retracts up by", "blocks", 0.0, 0.0, 64.0, 0.005),
		_number("retract_speed", "Retract speed", "blocks/s", 4.0, 0.0, 1000.0, 0.01),
		_flag("retract_inverted", "Retracted with Retract off", false),
		_number("retract_from", "Retract angle down (output)", "°", 0.0, -360.0, 360.0, 1.0),
		_number("retract_to", "Retract angle up (output)", "°", 0.0, -360.0, 360.0, 1.0),
		_number("fold_x", "Folded mass X (where its mass goes up)", "blocks", 0.0, -10000.0, 10000.0, 0.005),
		_number("fold_y", "Folded mass Y (all 0: straight up by Retracts up by)", "blocks", 0.0, -10000.0, 10000.0, 0.005),
		_number("fold_z", "Folded mass Z", "blocks", 0.0, -10000.0, 10000.0, 0.005),
		_number("drag_x", "Air drag outline it stands for, along X", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_y", "Air drag outline it stands for, along Y", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_z", "Air drag outline it stands for, along Z", "m²", 0.0, 0.0, 10000.0, 0.0001),
		_number("drag_at_x", "Where that outline is: X", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_y", "Where that outline is: Y", "blocks", 0.0, -1000.0, 1000.0, 0.005),
		_number("drag_at_z", "Where that outline is: Z", "blocks", 0.0, -1000.0, 1000.0, 0.005),
	]
	_table["pulley"] = [_number("belt", "Belt number (0 for no belt)", "", 1.0, 0.0, 99.0, 1.0)]
	_table["linkage_bar"] = [
		_choice("ends", "End joints", ["Ball joints", "Hinges about Y", "Hinges about Z"]),
	]

	# --- Fluid and engine ---
	_table["fluid_cylinder"] = [
		_number("bore", "Bore", "blocks", 0.6, 0.005, 16.0, 0.005),
		_number("stroke", "Stroke", "blocks", 1.0, 0.005, 64.0, 0.005),
		_choice("fluid", "Fluid", ["Hydraulic oil", "Gas"]),
		_flag("sensor_mode", "Sensor mode (outputs pressure)", false),
	]
	_table["pump"] = [
		_number("max_flow", "Max flow", "L/s", 1.0, 0.0, 10000.0, 0.01),
		_number("max_pressure", "Max pressure", "MPa", 10.0, 0.0, 1000.0, 0.1),
	]
	_table["valve"] = [_flag("open", "Open with no input", false)]
	_table["fuel_tank"] = [
		_number("energy_density", "Energy per volume", "MJ/L", 34.0, 0.0, 1000.0, 0.1),
		_number("fuel_density", "Fuel density", "kg/L", 0.75, 0.0, 30.0, 0.01),
		_number("fill", "Starting fill", "%", 100.0, 0.0, 100.0, 1.0),
	]
	_table["pressure_tank"] = [
		_number("pressure", "Starting pressure", "kPa", 101.3, 0.0, 1000000.0, 0.1),
	]
	_table["combustion_cylinder"] = [
		_number("bore", "Bore", "blocks", 0.6, 0.005, 16.0, 0.005),
		_number("stroke", "Stroke", "blocks", 0.6, 0.005, 64.0, 0.005),
		_flag("auto_spark", "Fires by itself at the top (when Spark is not linked)", true),
	]
	_table["compressor"] = [_number("pressure_ratio", "Pressure ratio", "", 8.0, 1.0, 100.0, 0.1)]
	_table["combustor"] = [_number("max_fuel_flow", "Max fuel flow", "L/s", 0.1, 0.0, 1000.0, 0.001)]
	_table["thruster"] = [
		_number("thrust", "Thrust", "N", 1000.0, 0.0, 1000000000.0, 1.0),
		_flag("ideal", "Runs without fuel", true),
	]
	_table["solid_rocket"] = [
		_number("thrust", "Thrust", "N", 5000.0, 0.0, 1000000000.0, 1.0),
		_number("burn_time", "Burn time", "s", 10.0, 0.0, 100000.0, 0.1),
		_flag("ideal", "Never burns out", false),
	]

	# --- Aero ---
	_table["propeller"] = [
		_number("blades", "Blade count", "", 4.0, 2.0, 12.0, 1.0),
		_number("pitch", "Blade pitch", "°", 20.0, 0.0, 90.0, 1.0),
	]
	_table["lift_gas_tank"] = [
		_number("lift_per_block", "Lift at sea level", "N per block", 1.0, 0.0, 1000000.0, 0.1),
	]

	# --- Logic ---
	var shown := _flag("visible_after_spawn", "Visible after spawn (weighs and collides, for checking)", false)
	_table["input_block"] = [
		_text("key", "Key", "W"),
		_choice("mode", "Mode", ["Hold", "Toggle", "Pulse"]),
		_choice("output", "Output", ["Boolean", "Number from two keys"]),
		_text("second_key", "Second key", "S"),
		shown,
	]
	_table["mouse_click"] = [
		_choice("button", "Mouse button", ["Left", "Right", "Middle"]),
		_choice("mode", "Mode", ["Hold", "Toggle", "Pulse"]),
		shown,
	]
	var pad_controls: Array = Gamepad.control_names()
	var second_control := _choice("second_control", "Second control (takes away)", pad_controls)
	second_control["default"] = "D-pad left"
	var first_control := _choice("control", "Control", pad_controls)
	first_control["default"] = "Left stick Y (up +)"
	_table["gamepad_input"] = [
		first_control,
		_choice("output", "Output", ["One control", "Number from two controls"]),
		second_control,
		_choice("mode", "Mode", ["Hold", "Toggle", "Pulse"]),
		_number("deadzone", "Dead zone (sticks and triggers)", "", 0.12, 0.0, 0.9, 0.01),
		_number("curve", "Response curve (1 straight, 2 soft middle)", "", 1.0, 0.2, 5.0, 0.05),
		_number("scale", "Value at full push", "", 1.0, -1000000.0, 1000000.0, 0.001),
		_flag("invert", "Invert", false),
		shown,
	]
	_table["boolean_gate"] = [
		_choice("operation", "Gate", ["AND", "OR", "NOT", "XOR", "NAND", "NOR", "Latch", "Timer"]),
		_number("seconds", "Timer length", "s", 1.0, 0.0, 100000.0, 0.01),
		shown,
	]
	_table["pwm_generator"] = [
		_number("frequency", "Frequency", "Hz", 2.0, 0.01, 120.0, 0.01),
		_number("duty", "Duty cycle", "%", 50.0, 0.0, 100.0, 0.1),
		shown,
	]
	_table["number_gate"] = [
		_choice("operation", "Operation", [
			"Constant", "Add", "Subtract", "Multiply", "Divide", "Absolute value",
			"Min", "Max", "Clamp", "Compare", "Select", "Map range", "Modulo", "Between",
		]),
		_number("value", "Constant", "", 0.0, -1000000000.0, 1000000000.0, 0.001),
		shown,
	]
	_table["pid_controller"] = [
		_number("kp", "Kp", "", 1.0, -1000000.0, 1000000.0, 0.001),
		_number("ki", "Ki", "", 0.0, -1000000.0, 1000000.0, 0.001),
		_number("kd", "Kd", "", 0.0, -1000000.0, 1000000.0, 0.001),
		_number("output_min", "Lowest output", "", -1.0, -1000000000.0, 1000000000.0, 0.001),
		_number("output_max", "Highest output", "", 1.0, -1000000000.0, 1000000000.0, 0.001),
		shown,
	]
	_table["distance_sensor"] = [_number("range", "Range", "m", 100.0, 0.0, 100000.0, 0.1)]
	_table["seeker"] = [
		_choice("looks_for", "Looks for", ["Air targets", "Ground targets", "Air, then ground"]),
		_number("range", "Range", "m", 4000.0, 0.0, 100000.0, 1.0),
		_number("cone", "Cone (each way from its front)", "°", 30.0, 0.5, 89.0, 0.5),
		_number("all_round", "Also sees all round within (0 off)", "m", 0.0, 0.0, 100000.0, 1.0),
		_choice("steer", "Steers what it is on", ["When let go", "Always", "Never"]),
		_number("turn_g", "Turn limit", "g", 20.0, 0.0, 200.0, 0.5),
		_number("delay", "Starts steering after being let go", "s", 0.5, 0.0, 30.0, 0.05),
		_number("fuse", "Near output within (proximity fuse, 0 off)", "m", 0.0, 0.0, 1000.0, 0.5),
		_flag("spread", "Split the targets with others let go at once", true),
		_choice("guide", "Looks and steers by", ["Its own nose", "Your aim (the crosshair)"]),
	]
	_table["radar"] = [_number("range", "Range", "m", 6000.0, 100.0, 100000.0, 10.0)]
	_table["countermeasures"] = [
		_choice("kind", "Lets go", ["Flares", "Chaff", "Smoke"]),
		_number("salvo", "Per press", "", 4.0, 1.0, 50.0, 1.0),
		_number("gap", "Between each in a salvo", "s", 0.12, 0.0, 5.0, 0.01),
		_number("load", "Carried", "", 60.0, 1.0, 1000.0, 1.0),
	]
	_table["ecm_pod"] = [
		_number("burst", "Jams for", "s", 8.0, 0.5, 120.0, 0.5),
		_number("cooldown", "Then cools down for", "s", 20.0, 0.0, 600.0, 0.5),
	]
	_table["stealth_system"] = [
		_number("share", "Enemy radars see you at this share of their range", "", 0.35, 0.05, 1.0, 0.01),
	]
	_table["drone_bay"] = [
		_text("build", "Saved build it holds", "Stealth Drone"),
		_number("count", "Stored", "", 6.0, 1.0, 12.0, 1.0),
		_number("missiles", "Missiles on each", "", 4.0, 0.0, 8.0, 1.0),
		_number("reload", "A missile is back after", "s", 6.0, 0.1, 600.0, 0.1),
		_number("rebuild", "A lost one is rebuilt after (0 never)", "s", 40.0, 0.0, 3600.0, 1.0),
		_number("fold", "Wings fold this far from the middle (0 off)", "m", 0.0, 0.0, 10.0, 0.005),
		_number("tap", "Only presses shorter than (0: any press)", "s", 0.0, 0.0, 5.0, 0.01),
	]
	_table["hud_indicator"] = [
		_text("label", "Text on the screen", "MODE"),
		_color("color", "Colour", Color(0.55, 1.0, 0.6)),
		_flag("show_value", "Show the Value after the text", false),
	]
	_table["instrument"] = [
		_choice("kind", "Shows", ["Airspeed", "Altitude", "Artificial horizon", "Fuel", "Value"]),
		_number("top", "Top of the dial (Airspeed m/s, Altitude m, Value)", "", 100.0, 0.000001, 1000000000.0, 0.001),
		_number("bottom", "Bottom of the dial (Value)", "", 0.0, -1000000000.0, 1000000000.0, 0.001),
		_text("label", "Name on the dial", ""),
	]
	_table["graph_display"] = [
		_number("window", "Time shown", "s", 10.0, 1.0, 600.0, 0.5),
		_number("low", "Bottom of the scale (same as top: automatic)", "", 0.0, -1000000000.0, 1000000000.0, 0.001),
		_number("high", "Top of the scale", "", 0.0, -1000000000.0, 1000000000.0, 0.001),
		_text("label_a", "Name of line A", "A"),
		_text("label_b", "Name of line B", "B"),
		_text("label_c", "Name of line C", "C"),
		_text("label_d", "Name of line D", "D"),
		_flag("on_screen", "Also show on screen while seated", true),
	]
	# A machine with this seat flies without the wear that hard manoeuvres
	# put on parts: only knocks against something count as crashes then.
	_table["seat"] = [
		_flag("g_proof", "No wear from hard flying (knocks still count)", false),
	]
	_table["ejection_seat"] = [
		_text("key", "Eject key", "O"),
		_number("clear", "Throws you clear by", "m", 20.0, 5.0, 100.0, 1.0),
		_flag("g_proof", "No wear from hard flying (knocks still count)", true),
	]
	_table["tailhook"] = [
		_number("reach", "Hook reaches down", "m", 4.0, 0.5, 20.0, 0.1),
	]
	_table["launch_bar"] = [
		_text("key", "Launch key", "U"),
	]
	_table["impact_detector"] = [
		_number("threshold", "Trigger above", "g", 10.0, 0.0, 100000.0, 0.1),
		_number("pulse", "Signal length", "s", 0.1, 0.0, 1000.0, 0.01),
	]
	_table["light_panel"] = [
		_color("color", "Light color", Color(1.0, 1.0, 1.0)),
		_number("brightness", "Brightness", "", 1.0, 0.0, 100.0, 0.1),
	]
	_table["vanish_block"] = [_flag("returns", "Comes back when the signal ends", false)]
	_table["camera"] = [_number("fov", "Field of view", "°", 75.0, 30.0, 120.0, 1.0)]

	# --- Combat ---
	_table["explosive_block"] = [_number("blast_radius", "Blast radius", "m", 2.0, 0.0, 1000.0, 0.05)]
	var round_blast := _number("round_blast", "Explosive rounds: blast radius (0 plain rounds)", "m", 0.0, 0.0, 10.0, 0.05)
	_table["machine_gun"] = [
		_number("fire_rate", "Fire rate", "rounds/s", 10.0, 0.0, 1000.0, 0.1),
		_number("range", "Range", "m", 500.0, 1.0, 10000.0, 1.0),
		_flag("unlimited_ammo", "Unlimited ammo", true),
		round_blast,
	]
	_table["hitscan_gun"] = [
		_number("fire_rate", "Fire rate", "rounds/s", 10.0, 0.0, 1000.0, 0.1),
		_number("range", "Range", "m", 500.0, 1.0, 10000.0, 1.0),
		_flag("unlimited_ammo", "Unlimited ammo", true),
		_number("cone", "Aiming cone (full angle)", "°", 60.0, 1.0, 360.0, 1.0),
		_choice("trigger", "Fires on", ["Left mouse button", "Right mouse button", "Fire input only"]),
		_choice("aims", "Aims at", ["Your aim", "A target near your aim (locks on)"]),
		round_blast,
	]
	var material_names: Array = []
	for material_id in MaterialLibrary.ids():
		material_names.append(MaterialLibrary.display_name(material_id))
	var projectile := _choice("projectile_material", "Projectile material", material_names)
	projectile["default"] = "Steel"
	# The cannon's bore and barrel length are its X/Y and Z dimensions.
	_table["reload_gate"] = [
		_number("reload_time", "Reload time", "s", 3.0, 0.0, 3600.0, 0.1),
		_number("reloads", "Reloads (0 for no limit)", "", 0.0, 0.0, 100000.0, 1.0),
		_number("safe_time", "Explosives safe after letting go", "s", 0.5, 0.0, 60.0, 0.05),
		_number("push_speed", "Pushes it off at", "m/s", 0.0, 0.0, 100.0, 0.1),
	]
	_table["large_cannon"] = [
		projectile,
		_flag("unlimited_ammo", "Unlimited ammo", true),
		_number("shell_blast", "Explosive shells: blast radius (0 solid shot)", "m", 0.0, 0.0, 100.0, 0.5),
	]
	_table["ammo_generator"] = [
		_choice("ammo_type", "Ammo type", ["Machine gun rounds", "Cannon shells"]),
		_number("rate", "Made per second", "", 5.0, 0.0, 10000.0, 0.1),
		_number("storage", "Total storage", "", 200.0, 0.0, 10000000.0, 1.0),
	]

	# --- Misc ---
	_table["magnet"] = [
		_number("strength", "Holding force", "N", 50000.0, 0.0, 1000000000.0, 100.0),
		_flag("on_unlinked", "On with no input", false),
		_flag("grabs_ground", "Grabs the ground and buildings too", false),
	]
	_table["winch"] = [
		_number("start_length", "Starting rope length", "m", 4.0, 0.5, 500.0, 0.1),
		_number("max_length", "Longest rope", "m", 40.0, 0.5, 500.0, 0.1),
		_number("reel_speed", "Reel speed", "m/s", 2.0, 0.0, 100.0, 0.1),
		_number("strength", "Breaking tension", "N", 100000.0, 0.0, 1000000000.0, 100.0),
		_flag("grabs_unlinked", "Hook grabs with no input", true),
	]
	_table["coupler"] = [
		_flag("couples_unlinked", "Couples with no input", true),
		_choice("fuel", "Fuel through the coupling", ["None", "Give fuel", "Take fuel"]),
		_number("fuel_rate", "Fuel flow", "L/s", 5.0, 0.0, 10000.0, 0.1),
	]
	_table["dynamic_offsetter"] = [
		_number("shift_x", "Shift X", "blocks", 0.0, -5.0, 5.0, 0.005),
		_number("shift_y", "Shift Y", "blocks", 0.0, -5.0, 5.0, 0.005),
		_number("shift_z", "Shift Z", "blocks", 0.0, -5.0, 5.0, 0.005),
		_number("turn_x", "Turn about X", "°", 0.0, -180.0, 180.0, 1.0),
		_number("turn_y", "Turn about Y", "°", 0.0, -180.0, 180.0, 1.0),
		_number("turn_z", "Turn about Z", "°", 0.0, -180.0, 180.0, 1.0),
	]


## The settings for one kind of part, in display order. Empty for plain shapes.
static func for_type(type: String) -> Array:
	if _table.is_empty():
		_build_table()
	return _table.get(type, [])


## A fresh set of default values for one kind of part.
static func defaults(type: String) -> Dictionary:
	var values: Dictionary = {}
	for setting in for_type(type):
		values[setting["id"]] = setting["default"]
	return values


## Forces one value into the form its setting allows.
static func clean_value(setting: Dictionary, value: Variant) -> Variant:
	var kind: String = setting["kind"]
	if kind == "number":
		if not (value is float or value is int):
			return setting["default"]
		var low: float = setting["min"]
		var high: float = setting["max"]
		return clampf(float(value), low, high)
	if kind == "flag":
		if value is bool:
			return value
		return setting["default"]
	if kind == "choice":
		var options: Array = setting["options"]
		if value is String and options.has(value):
			return value
		return setting["default"]
	if kind == "color":
		if value is Color:
			return value
		if value is String and Color.html_is_valid(value):
			return Color.html(value)
		return setting["default"]
	if value is String:
		return (value as String).substr(0, 24)
	return setting["default"]


## Turns settings read from a save file (or from anywhere) into a complete,
## valid set: missing values get defaults and unknown ones are dropped.
static func sanitize(type: String, raw: Variant) -> Dictionary:
	var given: Dictionary = {}
	if raw is Dictionary:
		given = raw
	var values: Dictionary = {}
	for setting in for_type(type):
		var id: String = setting["id"]
		if given.has(id):
			values[id] = clean_value(setting, given[id])
		else:
			values[id] = setting["default"]
	# A converted gear leg's fold (Build 85), on any kind of part: written by
	# the converter, never shown, kept only whole (10 numbers).
	var fold: Variant = given.get("leg_fold")
	if fold is Array and (fold as Array).size() == 10:
		var clean: Array = []
		for value in fold:
			clean.append(float(value) if (value is float or value is int) else 0.0)
		values["leg_fold"] = clean
	return values


## The same settings in a form that can be written to a save file.
static func to_plain(props: Dictionary) -> Dictionary:
	var plain: Dictionary = {}
	for id in props:
		var value: Variant = props[id]
		if value is Color:
			plain[id] = "#" + (value as Color).to_html(false)
		else:
			plain[id] = value
	return plain
