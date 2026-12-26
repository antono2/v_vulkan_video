// Download the tested V release when the user explicitly selects the fallback.
module testedv

import crypto.sha256
import os
import rand

const release = '0.5.2'

fn release_asset() !(string, string, string) {
	$if windows && amd64 {
		return 'v_windows.zip', '5f1d619b6b04a2b54b4ad21826a25bdcba2acf75a941c8f72fc95672b6b064ca', 'v.exe'
	} $else $if linux && amd64 {
		return 'v_linux.zip', '86caf9e70c3342d48ef19eb4f6c47b709f18c90ae86255520d5c29df6b482e23', 'v'
	} $else $if linux && arm64 {
		return 'v_linux_arm64.zip', '7e102f0ecc722bc59fea83ab1c99ae49c2f7be8f30abee9443220e452a439ed3', 'v'
	} $else {
		return error('The tested V release archive is unavailable on this platform.')
	}
}

fn command(args []string) ! {
	result := os.exec(args)
	if result.exit_code != 0 {
		return error('${args[0]} exited with status ${result.exit_code}\n${result.output}')
	}
}

fn compiler() !string {
	asset, digest, executable := release_asset()!
	cache := if os.user_os() == 'windows' { os.data_dir() } else { os.cache_dir() }
	root := os.join_path(cache, 'antono2', 'vkvideo', 'v-${release}-${digest[..12]}')
	binary := os.join_path(root, executable)
	if os.is_file(binary) {
		return binary
	}
	os.mkdir_all(os.dir(root))!
	stage := os.join_path(os.dir(root), '.v-release-' + rand.uuid_v4())
	os.mkdir(stage)!
	defer { os.rmdir_all(stage) or {} }
	archive := os.join_path(stage, asset)
	command(['curl', '--fail', '--location', '--retry', '3', '--silent', '--show-error', '--output',
		archive, 'https://github.com/vlang/v/releases/download/${release}/${asset}'])!
	if sha256.sum(os.read_bytes(archive)!).hex() != digest {
		return error('The tested V archive did not match its SHA-256 digest.')
	}
	$if windows {
		command(['tar.exe', '-xf', archive, '-C', stage])!
	} $else {
		command(['unzip', '-q', archive, '-d', stage])!
	}
	source := os.join_path(stage, 'v')
	if !os.is_file(os.join_path(source, executable)) {
		return error('The tested V archive did not contain ${executable}.')
	}
	os.rename_dir(source, root) or {
		if !os.is_file(binary) {
			return err
		}
	}
	return binary
}

pub fn run(script string, args []string) ! {
	// Windows cannot replace the executable of the setup script currently running.
	scratch := os.join_path(os.temp_dir(), 'vkvideo-tested-v-' + rand.uuid_v4())
	os.mkdir(scratch)!
	defer { os.rmdir_all(scratch) or {} }
	output := os.join_path(scratch, if os.user_os() == 'windows' { 'setup.exe' } else { 'setup' })
	mut env := os.environ()
	env.delete('VEXE')
	env['V_C_ERROR_BUG_REPORT_DISABLED'] = '1'
	mut invocation := ['-o', output, 'run', script]
	invocation << args.filter(it != '--tested-v')
	mut process := os.new_process(compiler()!)
	defer { process.close() }
	process.set_args(invocation)
	process.set_environment(env)
	process.wait()
	if process.code != 0 {
		return error('Build with tested V ${release} exited with status ${process.code}.')
	}
}
