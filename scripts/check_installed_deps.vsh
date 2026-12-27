#!/usr/bin/env -S v run

// Verify direct and transitive release pins against the installed Git checkouts.
// Companion tags require an explicit --tag-suffix module=suffix argument.
import os
import v.vmod

fn check_module(root string, modules string, suffixes map[string]string, imgui_revision string, mut checked map[string]string) ! {
	manifest := vmod.from_file(os.join_path(root, 'v.mod'))!
	for dependency in manifest.dependencies {
		name, declared_tag := dependency.rsplit_once('@') or {
			return error('Dependency is not pinned in ${root}: ${dependency}')
		}
		preview := name == 'antono2.imgui' && imgui_revision != ''
		tag := if preview { imgui_revision } else { declared_tag + suffixes[name] }
		if previous := checked[name] {
			if previous != tag {
				return error('Conflicting dependency pins for ${name}: ${previous} and ${tag}')
			}
			continue
		}
		module_dir := os.join_path(modules, ...name.split('.'))
		actual := os.execute('git -C ${os.quoted_path(module_dir)} rev-parse HEAD')
		ref := if preview { imgui_revision } else { 'refs/tags/${tag}^{commit}' }
		expected := os.exec(['git', '-C', module_dir, 'rev-parse', '--verify', ref])
		if actual.exit_code != 0 || expected.exit_code != 0 {
			return error('Cannot verify installed ${name}@${tag}: ${actual.output}${expected.output}')
		}
		if actual.output.trim_space() != expected.output.trim_space() {
			return error('Installed ${name} does not match ${tag}: ${actual.output.trim_space()}')
		}
		checked[name] = tag
		println('Verified ${name}@${tag}')
		check_module(module_dir, modules, suffixes, imgui_revision, mut checked)!
	}
}

fn check_dependencies() ! {
	mut suffixes := map[string]string{}
	mut imgui_revision := ''
	mut index := 1
	for index < os.args.len {
		if index + 1 >= os.args.len {
			return error('Usage: v run scripts/check_installed_deps.vsh [--tag-suffix module=suffix] [--imgui-revision SHA]')
		}
		if os.args[index] == '--imgui-revision' {
			ref := os.args[index + 1]
			if imgui_revision != '' || ref.len != 40 || !ref.bytes().all(it.is_hex_digit()) {
				return error('--imgui-revision requires one full Git commit SHA')
			}
			imgui_revision = ref.to_lower()
			index += 2
			continue
		}
		if os.args[index] != '--tag-suffix' {
			return error('Unknown dependency option: ${os.args[index]}')
		}
		name, suffix := os.args[index + 1].split_once('=') or {
			return error('--tag-suffix requires module=suffix')
		}
		if name == '' || suffix == '' || name in suffixes {
			return error('Invalid or repeated tag suffix: ${os.args[index + 1]}')
		}
		suffixes[name] = suffix
		index += 2
	}
	if imgui_revision != '' && 'antono2.imgui' in suffixes {
		return error('Choose either --imgui-revision or --tag-suffix for antono2.imgui')
	}
	root := os.dir(os.dir(os.real_path(@FILE)))
	configured := os.getenv('VMODULES')
	modules := if configured != '' { configured } else { os.join_path(os.home_dir(), '.vmodules') }
	mut checked := map[string]string{}
	check_module(root, modules, suffixes, imgui_revision, mut checked)!
	for name, _ in suffixes {
		if name !in checked {
			return error('Tag suffix did not match a dependency: ${name}')
		}
	}
}

fn main() {
	check_dependencies() or {
		eprintln(err)
		exit(1)
	}
}
