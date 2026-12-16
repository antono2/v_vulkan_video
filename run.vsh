#!/usr/bin/env -S v run

// Build with the selected V compiler and report actionable dependency errors.
import os
import rand
import v.vmod

fn build_hint(output string, dependencies []string) string {
	mut missing := []string{}
	for line in output.split_into_lines() {
		if line.contains('cannot import module') && line.contains('not found') {
			for dependency in dependencies {
				if line.contains('"${dependency}"') || line.contains('"${dependency}.') {
					if dependency !in missing {
						missing << dependency
					}
				}
			}
		}
	}
	if missing.len > 0 {
		next := if 'antono2.imgui' in missing {
			' Run `v run scripts/build_linux.vsh --skip-install` to build the native ImGui library.'
		} else {
			''
		}
		return 'Missing V modules: ${missing.join(', ')}. Run `v install ${missing.join(' ')}` with the same VMODULES setting.${next}'
	}

	result := output.to_lower()
	imgui := result.contains('cannot find -lvimgui')
		|| result.contains('library not found for -lvimgui')
		|| (result.contains('vimgui.lib') && result.contains('cannot open'))
		|| ((result.contains('cimgui.h') || result.contains('cimgui_impl.h') || result.contains('vimgui_variant.h')) && (result.contains('not found') || result.contains('no such file')))
		|| (result.contains('undefined reference') && (result.contains('to `ig') || result.contains('to `imgui_impl')))
	if imgui {
		return 'ImGui’s native library or headers are missing or incompatible. Run `v run scripts/build_linux.vsh --skip-install` to rebuild from the installed ImGui checkout. Keep its V bindings and native library from the same revision.'
	}
	if result.contains('cannot find -lglfw') || ((result.contains('glfw3.h')
		|| result.contains('vulkan/vulkan.h') || result.contains('volk.h'))
		&& (result.contains('not found') || result.contains('no such file'))) {
		return 'Native GLFW, Vulkan or Volk development files are missing. Run `v run scripts/setup_linux.vsh --check` to identify the missing package.'
	}
	for dependency in dependencies {
		if result.contains('unknown function: ${dependency}.') {
			return 'An API is missing from ${dependency}. Run `v update ${dependency}` for a VPM checkout, or update your Git checkout. If you rebuilt or updated ImGui, run `v run scripts/build_linux.vsh --skip-install` as well.'
		}
	}
	return ''
}

fn launch(args []string) !int {
	root := @DIR
	stage := os.join_path(os.vtmp_dir(), 'vkvideo-run-${rand.uuid_v4()}')
	os.mkdir_all(stage)!
	defer {
		os.rmdir_all(stage) or {}
	}
	player := os.join_path(stage, 'v_vulkan_video')
	result := os.exec([@VEXE, '-d', 'debug', '-cc', 'gcc', '-o', player, root])
	if result.output != '' {
		eprintln(result.output.trim_right('\r\n'))
	}
	if result.exit_code != 0 {
		manifest := vmod.from_file(os.join_path(root, 'v.mod'))!
		hint := build_hint(result.output, manifest.dependencies.map(it.all_before('@')))
		if hint != '' {
			return error(hint)
		}
		return error('V exited with status ${result.exit_code}. See its diagnostics above and run `v run scripts/doctor.vsh --profile release` to check the toolchain.')
	}
	mut process := os.new_process(player)
	defer {
		process.close()
	}
	process.set_args(if args.len > 0 && args[0] == '--' { args[1..] } else { args })
	process.wait()
	return process.code
}

$if !linux {
	eprintln('The development launcher targets Linux. On Windows, use `v run scripts/setup_windows.vsh`. See QUICKSTART.md for platform requirements.')
	exit(1)
}
exit(launch(os.args[1..]) or {
	eprintln('Could not launch the development player. ${err}')
	exit(1)
})
