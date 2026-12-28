#include "gate_vm.h"
#include "aero_kernel.h"
#include "drive_kernel.h"
#include "seek_kernel.h"
#include "stress_kernel.h"
#include "terrain_kernel.h"
#include "world_kernel.h"
#include "machine_kernel.h"
#include "combat_kernel.h"
#include "control_kernel.h"
#include "wheel_kernel.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_iw_native(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(iw::GateVM);
	GDREGISTER_CLASS(iw::AeroKernel);
	GDREGISTER_CLASS(iw::DriveKernel);
	GDREGISTER_CLASS(iw::SeekKernel);
	GDREGISTER_CLASS(iw::StressKernel);
	GDREGISTER_CLASS(iw::TerrainKernel);
	GDREGISTER_CLASS(iw::WorldKernel);
	GDREGISTER_CLASS(iw::MachineKernel);
	GDREGISTER_CLASS(iw::CombatKernel);
	GDREGISTER_CLASS(iw::ControlKernel);
	GDREGISTER_CLASS(iw::WheelKernel);
}

void uninitialize_iw_native(ModuleInitializationLevel p_level) {
}

extern "C" {
GDExtensionBool GDE_EXPORT iw_native_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, const GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_iw_native);
	init_obj.register_terminator(uninitialize_iw_native);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
