#include "control_kernel.h"
#include "aero_kernel.h"
#include "links.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>

#include <cmath>

using namespace godot;

namespace iw {

static inline double g_sign(double v) { return v == 0 ? 0.0 : (v < 0 ? -1.0 : 1.0); }
static inline double g_min(double a, double b) { return a < b ? a : b; }
static inline double deg_rad(double d) { return Math::deg_to_rad(d); }
static inline double rad_deg(double r) { return Math::rad_to_deg(r); }

static inline double prop(const Dictionary &p, const char *key, double fallback) {
	Variant v = p.get(String(key), fallback);
	return link_to_double(v);
}

void ControlKernel::setup(const Array &p_controls, const PackedInt32Array &p_same) {
	static const Variant k_uid = String("uid"), k_piece = String("piece"), k_props = String("props"),
			k_links = String("links"), k_axis = String("axis"), k_pivot = String("pivot"),
			k_setpoint = String("setpoint"), k_rate = String("rate"), k_hold = String("hold"),
			k_posed = String("posed"), k_panels = String("panels"), k_when_idle = String("when_idle");
	controls.clear();
	panels.clear();
	int32_t same_at = 0;
	for (int64_t i = 0; i < p_controls.size(); i++) {
		Dictionary d = p_controls[i];
		Control c;
		c.uid = d[k_uid];
		c.piece = d[k_piece];
		Dictionary props = d[k_props];
		c.p_default = deg_rad(prop(props, "default_angle", 0.0));
		c.p_positive = deg_rad(prop(props, "positive_angle", 90.0));
		c.p_negative = deg_rad(prop(props, "negative_angle", -90.0));
		c.p_speed = deg_rad(prop(props, "speed", 90.0));
		c.p_easing = deg_rad(prop(props, "easing", 360.0));
		c.hold_idle = String(props.get(k_when_idle, "Return to default angle")) == String("Hold position");
		c.links = d[k_links];
		c.has_angle = c.links.has(String("angle"));
		c.axis = d[k_axis];
		c.pivot = d[k_pivot];
		c.setpoint = d[k_setpoint];
		c.rate = d[k_rate];
		c.hold = d[k_hold];
		c.posed = d[k_posed];
		Array held = d[k_panels];
		c.first_panel = (int32_t)panels.size();
		c.panel_count = (int32_t)held.size();
		for (int64_t n = 0; n < held.size(); n++) {
			Array item = held[n];
			Panel p;
			p.base_arm = item[1];
			p.base_normal = item[2];
			p.piece = item[3];
			Array live = item[0];
			p.arm = live[1];
			p.normal = live[2];
			p.same = same_at < p_same.size() ? p_same[same_at] != 0 : true;
			same_at++;
			p.air = -1;
			p.moved = false;
			panels.push_back(p);
		}
		controls.push_back(c);
	}
}

int64_t ControlKernel::run(Object *p_spawner, double p_delta) {
	static const Variant k_angle = String("angle");
	static const String go_positive = "go_positive", go_negative = "go_negative", angle_in = "angle";
	static const StringName pieces_name = "_pieces";
	Links links;
	links.load(p_spawner);
	Dictionary pieces = p_spawner->get(pieces_name);
	int64_t moved = 0;
	for (Control &c : controls) {
		if (!pieces.has(c.piece)) {
			continue;   // destroyed
		}
		bool pos = links.input(c.links, go_positive, 0.0) != 0.0;
		bool neg = links.input(c.links, go_negative, 0.0) != 0.0;
		double target = c.p_default;
		bool commanded = true;
		if (pos && !neg) {
			target = c.p_positive;
		} else if (neg && !pos) {
			target = c.p_negative;
		} else if (c.has_angle) {
			target = deg_rad(links.input(c.links, angle_in, 0.0));
		} else {
			commanded = false;
			if (c.hold_idle) {
				target = c.hold;
			}
		}
		// _ease_toward, returned as a Vector2 (float)
		double setpoint = c.setpoint;
		double rate = c.rate;
		double error = target - setpoint;
		double approach = c.p_speed;
		if (c.p_easing > 0.0) {
			approach = g_min(c.p_speed, std::sqrt(2.0 * c.p_easing * std::fabs(error)));
			rate = Math::move_toward(rate, g_sign(error) * approach, c.p_easing * p_delta);
		} else {
			rate = g_sign(error) * approach;
		}
		real_t ex, ey;
		if (std::fabs(error) <= std::fabs(rate) * p_delta) {
			ex = (real_t)target;
			ey = (real_t)0.0;
		} else {
			ex = (real_t)(setpoint + rate * p_delta);
			ey = (real_t)rate;
		}
		c.setpoint = (double)ex;
		c.rate = (double)ey;
		if (commanded) {
			c.hold = c.setpoint;
		}
		double angle = c.setpoint;
		Dictionary out;
		out[k_angle] = rad_deg(angle);
		links.outputs[c.uid] = out;
		if (angle != c.posed) {
			c.posed = angle;
			// _pose_control_panels
			Basis turn(c.axis, (real_t)c.posed);
			for (int32_t n = 0; n < c.panel_count; n++) {
				Panel &p = panels[c.first_panel + n];
				if (!pieces.has(p.piece)) {
					continue;
				}
				if (p.same) {
					p.arm = c.pivot + turn.xform(p.base_arm - c.pivot);
					p.normal = turn.xform(p.base_normal);
				} else {
					p.arm = p.base_arm;
					p.normal = p.base_normal;
				}
				p.moved = true;
				moved++;
			}
		}
	}
	return moved;
}

void ControlKernel::map_air(const PackedInt32Array &p_air) {
	for (size_t n = 0; n < panels.size(); n++) {
		panels[n].air = (int64_t)n < p_air.size() ? p_air[n] : -1;
	}
}

void ControlKernel::pose_into(Object *p_air) {
	AeroKernel *air = Object::cast_to<AeroKernel>(p_air);
	if (air == nullptr) {
		return;
	}
	for (Panel &p : panels) {
		if (!p.moved) {
			continue;
		}
		p.moved = false;
		if (p.air >= 0 && p.air < (int32_t)air->panels.size()) {
			air->panels[p.air].arm = p.arm;
			air->panels[p.air].normal = p.normal;
		}
	}
}

PackedFloat64Array ControlKernel::state() const {
	PackedFloat64Array out;
	out.resize(controls.size() * 4);
	for (size_t i = 0; i < controls.size(); i++) {
		out.set(i * 4, controls[i].setpoint);
		out.set(i * 4 + 1, controls[i].rate);
		out.set(i * 4 + 2, controls[i].hold);
		out.set(i * 4 + 3, controls[i].posed);
	}
	return out;
}

void ControlKernel::set_state(const PackedFloat64Array &p_state) {
	for (size_t i = 0; i < controls.size() && (int64_t)(i * 4 + 3) < p_state.size(); i++) {
		controls[i].setpoint = p_state[i * 4];
		controls[i].rate = p_state[i * 4 + 1];
		controls[i].hold = p_state[i * 4 + 2];
		controls[i].posed = p_state[i * 4 + 3];
	}
}

PackedFloat64Array ControlKernel::angles() const {
	PackedFloat64Array out;
	out.resize(controls.size());
	for (size_t i = 0; i < controls.size(); i++) {
		out.set(i, controls[i].posed);
	}
	return out;
}

PackedVector3Array ControlKernel::poses() const {
	PackedVector3Array out;
	out.resize(panels.size() * 2);
	for (size_t n = 0; n < panels.size(); n++) {
		out.set(n * 2, panels[n].arm);
		out.set(n * 2 + 1, panels[n].normal);
	}
	return out;
}

PackedInt32Array ControlKernel::panel_pieces() const {
	PackedInt32Array out;
	out.resize(panels.size());
	for (size_t n = 0; n < panels.size(); n++) {
		out.set(n, (int32_t)panels[n].piece);
	}
	return out;
}

void ControlKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "controls", "same"), &ControlKernel::setup);
	ClassDB::bind_method(D_METHOD("run", "spawner", "delta"), &ControlKernel::run);
	ClassDB::bind_method(D_METHOD("map_air", "air"), &ControlKernel::map_air);
	ClassDB::bind_method(D_METHOD("pose_into", "air_kernel"), &ControlKernel::pose_into);
	ClassDB::bind_method(D_METHOD("state"), &ControlKernel::state);
	ClassDB::bind_method(D_METHOD("set_state", "state"), &ControlKernel::set_state);
	ClassDB::bind_method(D_METHOD("angles"), &ControlKernel::angles);
	ClassDB::bind_method(D_METHOD("poses"), &ControlKernel::poses);
	ClassDB::bind_method(D_METHOD("panel_pieces"), &ControlKernel::panel_pieces);
}

} // namespace iw
