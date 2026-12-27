// Discovers Vulkan queues and H.264 decode capabilities and creates the selected device context.
module main

import antono2.vulkan as vk
import os
import antono2.vkmemalloc as vkmem
import antono2.glfw
import math

struct DeviceContext {
mut:
	vk_debug_utils            vk.DebugUtilsMessengerEXT = unsafe { nil }
	use_gpu_index             int
	gpus                      []vk.PhysicalDevice
	queue_families            []QueueFamilyProperties
	video_decode_family       u32                               = vk.queue_family_ignored
	graphics_queue            vk.Queue                          = unsafe { nil }
	video_decode_queue        vk.Queue                          = unsafe { nil }
	features2                 vk.PhysicalDeviceFeatures2        = vk.PhysicalDeviceFeatures2{}
	vulkan12_features         vk.PhysicalDeviceVulkan12Features = vk.PhysicalDeviceVulkan12Features{}
	vulkan13_features         vk.PhysicalDeviceVulkan13Features = vk.PhysicalDeviceVulkan13Features{}
	video_profile_info        vk.VideoProfileInfoKHR
	video_decode_h264         VideoDecodeH264
	video_capabilities        vk.VideoCapabilitiesKHR = vk.VideoCapabilitiesKHR{}
	video_decode_capabilities vk.VideoDecodeCapabilitiesKHR
pub mut:
	vk_instance                      vk.Instance = unsafe { nil }
	vk_device                        vk.Device   = unsafe { nil }
	swapchain                        Swapchain // @[required]
	sampler                          vk.Sampler = unsafe { nil }
	memory_allocator                 vkmem.Allocator
	sampler_ycbcr_conversion         vk.SamplerYcbcrConversion
	video_decode_bitstream_alignment vk.DeviceSize = 1
	graphics_family                  u32           = vk.queue_family_ignored
}

struct VideoDecodeH264 {
mut:
	profile      vk.VideoDecodeH264ProfileInfoKHR  = vk.VideoDecodeH264ProfileInfoKHR{}
	capabilities vk.VideoDecodeH264CapabilitiesKHR = vk.VideoDecodeH264CapabilitiesKHR{}
}

struct VideoDecodeRequirements {
	profile_idc u32
	level_idc   u32
	width       u32
	height      u32
	dpb_slots   u32
	references  u32
}

// H.264 stores the level number in the SPS (40 means level 4.0), while
// StdVideoH264LevelIdc is an ordinal enum (level 4.0 is 10).
fn std_h264_level_idc(level_idc u32) vk.StdVideoH264LevelIdc {
	return match level_idc {
		10 { ._1_0 }
		11 { ._1_1 }
		12 { ._1_2 }
		13 { ._1_3 }
		20 { ._2_0 }
		21 { ._2_1 }
		22 { ._2_2 }
		30 { ._3_0 }
		31 { ._3_1 }
		32 { ._3_2 }
		40 { ._4_0 }
		41 { ._4_1 }
		42 { ._4_2 }
		50 { ._5_0 }
		51 { ._5_1 }
		52 { ._5_2 }
		60 { ._6_0 }
		61 { ._6_1 }
		62 { ._6_2 }
		else { .invalid }
	}
}

fn h264_level_issue(required u32, supported vk.StdVideoH264LevelIdc) string {
	level := std_h264_level_idc(required)
	if level == .invalid {
		return 'H.264 level_idc ${required} is unsupported'
	}
	if u32(supported) > u32(vk.StdVideoH264LevelIdc._6_2) {
		return 'device reported an invalid H.264 level limit'
	}
	if u32(level) > u32(supported) {
		levels := [u32(10), 11, 12, 13, 20, 21, 22, 30, 31, 32, 40, 41, 42, 50, 51, 52, 60, 61,
			62]
		maximum := levels[int(u32(supported))]
		return 'video requires H.264 level ${required / 10}.${required % 10}; device supports up to ${maximum / 10}.${maximum % 10}'
	}
	return ''
}

struct QueueFamilyProperties {
mut:
	properties       vk.QueueFamilyProperties2
	properties_video vk.QueueFamilyVideoPropertiesKHR
}

enum QueueType {
	graphics
	video_decode
}

fn vulkan_debug_callback(messageSeverity vk.DebugUtilsMessageSeverityFlagBitsEXT, messageType vk.DebugUtilsMessageTypeFlagsEXT, data &vk.DebugUtilsMessengerCallbackDataEXT, userData voidptr) vk.Bool32 {
	if int(messageSeverity) & int(vk.DebugUtilsMessageSeverityFlagBitsEXT.error) != 0 {
		println(unsafe { data.pMessage.vstring() })
	}
	return 0
}

fn (mut ctx DeviceContext) initialize() {
	ctx.initialize_vk_instance()
	ctx.enumerate_gpus()
}

fn (mut ctx DeviceContext) shutdown() {
	if !isnil(ctx.vk_device) {
		ctx.swapchain.shutdown()
	}
	if !isnil(ctx.sampler_ycbcr_conversion) {
		vk.destroy_sampler_ycbcr_conversion(ctx.vk_device, ctx.sampler_ycbcr_conversion,
			unsafe { nil })
		ctx.sampler_ycbcr_conversion = unsafe { nil }
	}
	ctx.memory_allocator.destroy()
	if !isnil(ctx.vk_device) {
		vk.destroy_device(ctx.vk_device, unsafe { nil })
		ctx.vk_device = unsafe { nil }
	}
	ctx.shutdown_instance_resources()
}

// Release resources created before logical-device selection. This is also used
// when no installed GPU supports the requested Vulkan Video profile.
fn (mut ctx DeviceContext) shutdown_instance_resources() {
	if !isnil(ctx.swapchain.surface) && !isnil(ctx.vk_instance) {
		vk.destroy_surface_khr(ctx.vk_instance, ctx.swapchain.surface, unsafe { nil })
		ctx.swapchain.surface = unsafe { nil }
	}
	$if debug ? {
		if !isnil(ctx.vk_debug_utils) {
			vk.destroy_debug_utils_messenger_ext(ctx.vk_instance, ctx.vk_debug_utils,
				unsafe { nil })
			ctx.vk_debug_utils = unsafe { nil }
		}
	}
	if !isnil(ctx.vk_instance) {
		vk.destroy_instance(ctx.vk_instance, unsafe { nil })
		ctx.vk_instance = unsafe { nil }
	}
}

fn (mut ctx DeviceContext) initialize_device(use_gpu_index u32, h264_profile_idc u32,
	metadata VideoMetadata) bool {
	mut no_queue_family_properties := unsafe { &vk.QueueFamilyProperties2(nil) }
	mut family_props_count := u32(0)
	ctx.use_gpu_index = int(use_gpu_index)
	gpu := ctx.get_gpu_current()
	mut gpu_properties := vk.PhysicalDeviceProperties{}
	vk.get_physical_device_properties(gpu, mut &gpu_properties)
	gpu_name := unsafe { cstring_to_vstring(&gpu_properties.deviceName[0]) }
	println('Vulkan device: ${gpu_name}')
	vk.get_physical_device_queue_family_properties2(gpu, &family_props_count, mut
		no_queue_family_properties)
	mut family_props_video := []vk.QueueFamilyVideoPropertiesKHR{len: int(family_props_count), init: vk.QueueFamilyVideoPropertiesKHR{}}
	mut family_props := []vk.QueueFamilyProperties2{len: int(family_props_count), init: vk.QueueFamilyProperties2{}}

	for i in 0 .. family_props_count {
		mut prop := unsafe { &family_props[i] }
		mut video_prop := unsafe { &family_props_video[i] }
		prop.pNext = video_prop
	}
	mut p_family_props := unsafe { &vk.QueueFamilyProperties2(family_props.data) }
	vk.get_physical_device_queue_family_properties2(gpu, &family_props_count, mut p_family_props)
	ctx.queue_families = []QueueFamilyProperties{len: int(family_props_count), init: QueueFamilyProperties{}}
	for i in 0 .. family_props_count {
		ctx.queue_families[i].properties = family_props[i]
		ctx.queue_families[i].properties_video = family_props_video[i]

		queue_family := ctx.queue_families[i].properties.queueFamilyProperties
		mut supports_present := vk.Bool32(0)
		vk.get_physical_device_surface_support_khr(gpu, u32(i), ctx.swapchain.surface,
			&supports_present)
		if queue_family.queueCount > 0
			&& (queue_family.queueFlags & vk.QueueFlags(vk.QueueFlagBits.graphics)) != 0
			&& supports_present == vk._true {
			if ctx.graphics_family == vk.queue_family_ignored {
				ctx.graphics_family = u32(i)
			}
		}
		if queue_family.queueCount > 0
			&& (queue_family.queueFlags & vk.QueueFlags(vk.QueueFlagBits.video_decode)) != 0 {
			if ctx.video_decode_family == vk.queue_family_ignored {
				// H264
				if (int(ctx.queue_families[i].properties_video.videoCodecOperations) & int(vk.VideoCodecOperationFlagBitsKHR.decode_h264)) != 0 {
					ctx.video_decode_family = u32(i)
				}
			}
		}
	}
	if ctx.graphics_family == vk.queue_family_ignored {
		panic('Selected Vulkan device has no graphics queue family that can present to this surface')
	}
	if ctx.video_decode_family == vk.queue_family_ignored {
		panic('Selected Vulkan device has no queue family supporting Vulkan Video H.264 decode')
	}

	ctx.features2.pNext = &ctx.vulkan12_features
	ctx.vulkan12_features.pNext = &ctx.vulkan13_features
	vk.get_physical_device_features2(gpu, mut &ctx.features2)

	mut default_prior := f32(1.0)
	mut device_queue_ci := [
		vk.DeviceQueueCreateInfo{
			queueFamilyIndex: ctx.graphics_family
			queueCount:       1
			pQueuePriorities: &default_prior
			flags:            0 // If not 0, use vk.get_device_queue2 below
		},
	]
	if ctx.video_decode_family != ctx.graphics_family {
		device_queue_ci << vk.DeviceQueueCreateInfo{
			queueFamilyIndex: ctx.video_decode_family
			queueCount:       1
			pQueuePriorities: &default_prior
			flags:            0 // If not 0, use vk.get_device_queue2 below
		}
	}

	mut active_device_extensions := [vk.khr_swapchain_extension_name,
		vk.khr_video_queue_extension_name, vk.khr_video_decode_queue_extension_name,
		vk.khr_video_decode_h264_extension_name]
	memory_budget_supported := vkmem.supports_memory_budget(gpu)
	if memory_budget_supported {
		active_device_extensions << vk.ext_memory_budget_extension_name
	}

	sampler_ycbcr_conversion_features := vk.PhysicalDeviceSamplerYcbcrConversionFeatures{
		samplerYcbcrConversion: vk._true
	}
	ctx.vulkan13_features.pNext = &sampler_ycbcr_conversion_features

	mut device_create_info := vk.DeviceCreateInfo{
		pNext:                   &ctx.features2
		queueCreateInfoCount:    u32(device_queue_ci.len)
		pQueueCreateInfos:       device_queue_ci.data
		enabledExtensionCount:   u32(active_device_extensions.len)
		ppEnabledExtensionNames: active_device_extensions.data
	}

	res := vk.create_device(gpu, &device_create_info, unsafe { nil }, &ctx.vk_device)
	if res != vk.Result.success {
		mut error_msg := 'Could not create vulkan device\n\t-> VkResult: ${res}\n'
		if res == .error_extension_not_present {
			error_msg += '\t\tPlease make sure your device supports these extensions:\n'
			for _, e in active_device_extensions {
				error_msg += '\t\t\t${unsafe { e.vstring() }}\n'
			}
		}
		panic(error_msg)
	}
	vk.load_device_commands(ctx.vk_device)

	vk.get_device_queue(ctx.vk_device, ctx.graphics_family, 0, &ctx.graphics_queue)
	if isnil(ctx.graphics_queue) {
		panic('Could not get device queue for graphics')
	}
	vk.get_device_queue(ctx.vk_device, ctx.video_decode_family, 0, &ctx.video_decode_queue)
	if isnil(ctx.video_decode_queue) {
		panic('Could not get device queue for video decoding')
	}

	ctx.video_profile_info.videoCodecOperation = vk.VideoCodecOperationFlagBitsKHR.decode_h264
	ctx.video_profile_info.chromaSubsampling = vk.VideoChromaSubsamplingFlagsKHR(vk.VideoChromaSubsamplingFlagBitsKHR._420)
	ctx.video_profile_info.chromaBitDepth = vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
	ctx.video_profile_info.lumaBitDepth = vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
	ctx.video_profile_info.pNext = &ctx.video_decode_h264.profile

	ctx.video_decode_h264.profile.stdProfileIdc = unsafe { vk.StdVideoH264ProfileIdc(h264_profile_idc) }
	ctx.video_decode_h264.profile.pictureLayout = vk.VideoDecodeH264PictureLayoutFlagBitsKHR.progressive

	ctx.video_capabilities.pNext = &ctx.video_decode_capabilities

	ctx.video_decode_capabilities.pNext = &ctx.video_decode_h264.capabilities

	capabilities_result := vk.get_physical_device_video_capabilities_khr(gpu,
		&ctx.video_profile_info, mut &ctx.video_capabilities)
	if capabilities_result != .success {
		panic('Could not query selected GPU H.264 video capabilities: ${capabilities_result}')
	}

	ctx.video_decode_bitstream_alignment = math.max(ctx.video_decode_bitstream_alignment,
		ctx.video_capabilities.minBitstreamBufferOffsetAlignment)
	ctx.video_decode_bitstream_alignment = math.max(ctx.video_decode_bitstream_alignment,
		ctx.video_capabilities.minBitstreamBufferSizeAlignment)

	allocator_create_info := vkmem.AllocatorCreateInfo{
		physical_device:       ctx.get_gpu_current()
		device:                ctx.get_vk_device()
		memory_budget_enabled: memory_budget_supported
	}

	ctx.memory_allocator = vkmem.new(allocator_create_info)
	profile_list := vk.VideoProfileListInfoKHR{
		profileCount: 1
		pProfiles:    &ctx.video_profile_info
	}
	decode_output_usage := vk.ImageUsageFlags(u32(vk.ImageUsageFlagBits.video_decode_dst) | u32(vk.ImageUsageFlagBits.transfer_src))
	decode_output_format := query_video_format(ctx.get_gpu_current(), &profile_list,
		decode_output_usage) or {
		panic('No Vulkan Video decode-output format supports transfer to the display image')
	}

	mut sampler_ycbcr_conversion_ci := vk.SamplerYcbcrConversionCreateInfo{
		format:                      decode_output_format.format
		ycbcrModel:                  ycbcr_model_for_video(metadata)
		ycbcrRange:                  if metadata.video_full_range {
			vk.SamplerYcbcrRange.itu_full
		} else {
			vk.SamplerYcbcrRange.itu_narrow
		}
		components:                  vk.ComponentMapping{
			r: vk.ComponentSwizzle.identity
			g: vk.ComponentSwizzle.identity
			b: vk.ComponentSwizzle.identity
			a: vk.ComponentSwizzle.identity
		}
		xChromaOffset:               vk.ChromaLocation.midpoint
		yChromaOffset:               vk.ChromaLocation.midpoint
		chromaFilter:                vk.Filter.nearest
		forceExplicitReconstruction: 0
	}

	conversion_result := vk.create_sampler_ycbcr_conversion(ctx.vk_device,
		&sampler_ycbcr_conversion_ci, unsafe { nil }, &ctx.sampler_ycbcr_conversion)
	if conversion_result != .success {
		panic('Could not create metadata-aware Vulkan YCbCr conversion: ${conversion_result}')
	}
	println('Decode output format: ${decode_output_format.format}')
	println('Color conversion: ${ycbcr_model_name(sampler_ycbcr_conversion_ci.ycbcrModel)}, ${if metadata.video_full_range {
		'full range'
	} else {
		'limited range'
	}}')

	return true
}

fn ycbcr_model_for_video(metadata VideoMetadata) vk.SamplerYcbcrModelConversion {
	// VkSamplerYcbcrConversionCreateInfo::ycbcrModel describes the conversion
	// matrix, so use the H.264 VUI matrix_coefficients field rather than colour
	// primaries. When the stream omits a colour description, use the common
	// HD/SD convention instead of treating YCbCr planes as RGB components.
	if metadata.colour_description_present {
		return match metadata.matrix_coefficients {
			0 { vk.SamplerYcbcrModelConversion.ycbcr_identity }
			1 { vk.SamplerYcbcrModelConversion.ycbcr709 }
			5, 6 { vk.SamplerYcbcrModelConversion.ycbcr601 }
			9, 10 { vk.SamplerYcbcrModelConversion.ycbcr2020 }
			else { inferred_ycbcr_model(metadata.coded_height) }
		}
	}
	return inferred_ycbcr_model(metadata.coded_height)
}

fn inferred_ycbcr_model(coded_height u32) vk.SamplerYcbcrModelConversion {
	return if coded_height >= 720 {
		vk.SamplerYcbcrModelConversion.ycbcr709
	} else {
		vk.SamplerYcbcrModelConversion.ycbcr601
	}
}

fn ycbcr_model_name(model vk.SamplerYcbcrModelConversion) string {
	return match model {
		.ycbcr709 { 'BT.709' }
		.ycbcr601 { 'BT.601' }
		.ycbcr2020 { 'BT.2020' }
		else { 'identity/unspecified' }
	}
}

fn device_supports_extensions(gpu vk.PhysicalDevice, required_extensions []&u8) bool {
	return missing_device_extensions(gpu, required_extensions).len == 0
}

fn missing_device_extensions(gpu vk.PhysicalDevice, required_extensions []&u8) []string {
	mut count := u32(0)
	mut no_extensions := unsafe { &vk.ExtensionProperties(nil) }
	if vk.enumerate_device_extension_properties(gpu, unsafe { nil }, &count, mut no_extensions) != .success {
		return ['could not enumerate device extensions']
	}
	mut extensions := []vk.ExtensionProperties{len: int(count)}
	mut extensions_data := unsafe { &vk.ExtensionProperties(extensions.data) }
	if vk.enumerate_device_extension_properties(gpu, unsafe { nil }, &count, mut extensions_data) != .success {
		return ['could not read device extensions']
	}
	mut missing := []string{}
	for required in required_extensions {
		required_name := unsafe { cstring_to_vstring(required) }
		mut found := false
		for i in 0 .. count {
			available_name := unsafe { cstring_to_vstring(&extensions[i].extensionName[0]) }
			if available_name == required_name {
				found = true
				break
			}
		}
		if !found {
			missing << required_name
		}
	}
	return missing
}

fn (ctx DeviceContext) h264_decode_gpu_diagnostics(requirements VideoDecodeRequirements) []string {
	return ctx.h264_decode_gpu_diagnostics_for_output_mode(requirements, .automatic)
}

fn (ctx DeviceContext) h264_decode_gpu_diagnostics_for_output_mode(requirements VideoDecodeRequirements,
	output_mode DecodeOutputMode) []string {
	required_extensions := [vk.khr_swapchain_extension_name, vk.khr_video_queue_extension_name,
		vk.khr_video_decode_queue_extension_name, vk.khr_video_decode_h264_extension_name]
	if ctx.gpus.len == 0 {
		return ['No Vulkan physical devices were found.']
	}
	mut diagnostics := []string{}
	for gpu in ctx.gpus {
		mut properties := vk.PhysicalDeviceProperties{}
		vk.get_physical_device_properties(gpu, mut &properties)
		name := unsafe { cstring_to_vstring(&properties.deviceName[0]) }
		missing := missing_device_extensions(gpu, required_extensions)
		if missing.len > 0 {
			diagnostics << '${name}: missing ${missing.join(', ')}'
		} else if !gpu_supports_h264_profile(gpu, requirements.profile_idc) {
			diagnostics << '${name}: H.264 ${h264_profile_name(requirements.profile_idc)} Profile, 8-bit 4:2:0 progressive decode is not supported'
		} else if !gpu_supports_h264_output_mode(gpu, requirements.profile_idc, output_mode) {
			diagnostics << '${name}: requested ${decode_output_mode_name(output_mode)} DPB/output mode is unavailable; supports ${gpu_h264_output_mode_names(gpu, requirements.profile_idc)}'
		} else if !device_has_required_queues(ctx, gpu) {
			diagnostics << '${name}: required extensions/profile exist, but no compatible graphics, presentation and decode queue combination was found'
		} else if gpu_h264_stream_issue(gpu, requirements, output_mode) != '' {
			diagnostics << '${name}: ${gpu_h264_stream_issue(gpu, requirements, output_mode)}'
		} else {
			diagnostics << '${name}: compatible (DPB/output: ${gpu_h264_output_mode_names(gpu, requirements.profile_idc)})'
		}
	}
	return diagnostics
}

fn (ctx DeviceContext) gpu_count() int {
	return ctx.gpus.len
}

fn (ctx DeviceContext) is_h264_decode_gpu_compatible(gpu_index int, requirements VideoDecodeRequirements) bool {
	return ctx.is_h264_decode_gpu_compatible_for_output_mode(gpu_index, requirements, .automatic)
}

fn (ctx DeviceContext) is_h264_decode_gpu_compatible_for_output_mode(gpu_index int,
	requirements VideoDecodeRequirements,
	output_mode DecodeOutputMode) bool {
	if gpu_index < 0 || gpu_index >= ctx.gpus.len {
		return false
	}
	gpu := ctx.gpus[gpu_index]
	required_extensions := [vk.khr_swapchain_extension_name, vk.khr_video_queue_extension_name,
		vk.khr_video_decode_queue_extension_name, vk.khr_video_decode_h264_extension_name]
	return device_supports_extensions(gpu, required_extensions)
		&& device_has_required_queues(ctx, gpu)
		&& gpu_supports_h264_profile(gpu, requirements.profile_idc)
		&& gpu_supports_h264_output_mode(gpu, requirements.profile_idc, output_mode)
		&& gpu_h264_stream_issue(gpu, requirements, output_mode) == ''
}

fn device_has_required_queues(ctx &DeviceContext, gpu vk.PhysicalDevice) bool {
	mut family_count := u32(0)
	mut no_properties := unsafe { &vk.QueueFamilyProperties2(nil) }
	vk.get_physical_device_queue_family_properties2(gpu, &family_count, mut no_properties)
	mut video_props := []vk.QueueFamilyVideoPropertiesKHR{len: int(family_count), init: vk.QueueFamilyVideoPropertiesKHR{}}
	mut family_props := []vk.QueueFamilyProperties2{len: int(family_count), init: vk.QueueFamilyProperties2{}}
	for i in 0 .. family_count {
		unsafe {
			family_props[i].pNext = &video_props[i]
		}
	}
	mut props_data := unsafe { &vk.QueueFamilyProperties2(family_props.data) }
	vk.get_physical_device_queue_family_properties2(gpu, &family_count, mut props_data)
	mut has_graphics_and_present := false
	mut has_h264_decode := false
	for i in 0 .. family_count {
		queue := family_props[i].queueFamilyProperties
		if queue.queueCount == 0 {
			continue
		}
		mut supports_present := vk.Bool32(0)
		vk.get_physical_device_surface_support_khr(gpu, u32(i), ctx.swapchain.surface,
			&supports_present)
		has_graphics_and_present = has_graphics_and_present
			|| ((queue.queueFlags & vk.QueueFlags(vk.QueueFlagBits.graphics)) != 0
				&& supports_present == vk._true)
		has_h264_decode = has_h264_decode
			|| ((queue.queueFlags & vk.QueueFlags(vk.QueueFlagBits.video_decode)) != 0 && (video_props[i].videoCodecOperations & vk.VideoCodecOperationFlagsKHR(vk.VideoCodecOperationFlagBitsKHR.decode_h264)) != 0)
	}
	return has_graphics_and_present && has_h264_decode
}

fn (ctx DeviceContext) find_h264_decode_gpu(requirements VideoDecodeRequirements) ?u32 {
	return ctx.find_h264_decode_gpu_for_output_mode(requirements, .automatic)
}

fn (ctx DeviceContext) find_h264_decode_gpu_for_output_mode(requirements VideoDecodeRequirements,
	output_mode DecodeOutputMode) ?u32 {
	for gpu_index, _ in ctx.gpus {
		if ctx.is_h264_decode_gpu_compatible_for_output_mode(gpu_index, requirements, output_mode) {
			return u32(gpu_index)
		}
	}
	return none
}

fn gpu_supports_h264_profile(gpu vk.PhysicalDevice, h264_profile_idc u32) bool {
	_ := gpu_h264_decode_capability_flags(gpu, h264_profile_idc) or { return false }
	return true
}

fn gpu_h264_stream_issue(gpu vk.PhysicalDevice, requirements VideoDecodeRequirements,
	requested_mode DecodeOutputMode) string {
	mut h264_profile := vk.VideoDecodeH264ProfileInfoKHR{
		stdProfileIdc: unsafe { vk.StdVideoH264ProfileIdc(requirements.profile_idc) }
		pictureLayout: .progressive
	}
	mut profile := vk.VideoProfileInfoKHR{
		pNext:               &h264_profile
		videoCodecOperation: .decode_h264
		chromaSubsampling:   vk.VideoChromaSubsamplingFlagsKHR(vk.VideoChromaSubsamplingFlagBitsKHR._420)
		lumaBitDepth:        vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
		chromaBitDepth:      vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
	}
	mut h264_caps := vk.VideoDecodeH264CapabilitiesKHR{}
	mut decode_caps := vk.VideoDecodeCapabilitiesKHR{
		pNext: &h264_caps
	}
	mut caps := vk.VideoCapabilitiesKHR{
		pNext: &decode_caps
	}
	if vk.get_physical_device_video_capabilities_khr(gpu, &profile, mut &caps) != .success {
		return 'could not query H.264 decode capabilities'
	}
	level_issue := h264_level_issue(requirements.level_idc, h264_caps.maxLevelIdc)
	if level_issue != '' {
		return level_issue
	}
	if requirements.width < caps.minCodedExtent.width
		|| requirements.height < caps.minCodedExtent.height
		|| requirements.width > caps.maxCodedExtent.width
		|| requirements.height > caps.maxCodedExtent.height {
		return 'coded extent ${requirements.width}x${requirements.height} is outside supported ${caps.minCodedExtent.width}x${caps.minCodedExtent.height}–${caps.maxCodedExtent.width}x${caps.maxCodedExtent.height}'
	}
	if requirements.dpb_slots > caps.maxDpbSlots {
		return 'video requires ${requirements.dpb_slots} DPB slots; device supports ${caps.maxDpbSlots}'
	}
	if requirements.references > caps.maxActiveReferencePictures {
		return 'video requires ${requirements.references} active references; device supports ${caps.maxActiveReferencePictures}'
	}
	supports_coincident := (decode_caps.flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_coincide)) != 0
	supports_distinct := (decode_caps.flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_distinct)) != 0
	mode := select_decode_output_mode(requested_mode, supports_coincident, supports_distinct) or {
		return 'requested DPB/output mode is unavailable'
	}
	profile_list := vk.VideoProfileListInfoKHR{
		profileCount: 1
		pProfiles:    &profile
	}
	output_usage := vk.ImageUsageFlags(u32(vk.ImageUsageFlagBits.video_decode_dst) | u32(vk.ImageUsageFlagBits.transfer_src))
	_ := query_video_format(gpu, &profile_list, output_usage) or {
		return 'no decode-output format supports transfer to the display image'
	}
	dpb_usage := if mode == .coincident {
		vk.ImageUsageFlags(u32(vk.ImageUsageFlagBits.video_decode_dpb) | u32(vk.ImageUsageFlagBits.video_decode_dst) | u32(vk.ImageUsageFlagBits.transfer_src))
	} else {
		vk.ImageUsageFlags(vk.ImageUsageFlagBits.video_decode_dpb)
	}
	_ := query_video_format(gpu, &profile_list, dpb_usage) or {
		return 'no DPB format supports the selected decode mode'
	}
	return ''
}

fn gpu_h264_decode_capability_flags(gpu vk.PhysicalDevice,
	h264_profile_idc u32) ?vk.VideoDecodeCapabilityFlagsKHR {
	mut h264_profile := vk.VideoDecodeH264ProfileInfoKHR{
		stdProfileIdc: unsafe { vk.StdVideoH264ProfileIdc(h264_profile_idc) }
		pictureLayout: vk.VideoDecodeH264PictureLayoutFlagBitsKHR.progressive
	}
	profile := vk.VideoProfileInfoKHR{
		pNext:               &h264_profile
		videoCodecOperation: vk.VideoCodecOperationFlagBitsKHR.decode_h264
		chromaSubsampling:   vk.VideoChromaSubsamplingFlagsKHR(vk.VideoChromaSubsamplingFlagBitsKHR._420)
		lumaBitDepth:        vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
		chromaBitDepth:      vk.VideoComponentBitDepthFlagsKHR(vk.VideoComponentBitDepthFlagBitsKHR._8)
	}
	mut h264_caps := vk.VideoDecodeH264CapabilitiesKHR{}
	mut decode_caps := vk.VideoDecodeCapabilitiesKHR{
		pNext: &h264_caps
	}
	mut caps := vk.VideoCapabilitiesKHR{
		pNext: &decode_caps
	}
	if vk.get_physical_device_video_capabilities_khr(gpu, &profile, mut &caps) != .success {
		return none
	}
	return decode_caps.flags
}

fn decode_output_mode_name(mode DecodeOutputMode) string {
	return match mode {
		.automatic { 'automatic' }
		.coincident { 'coincident' }
		.distinct { 'distinct' }
	}
}

fn gpu_supports_h264_output_mode(gpu vk.PhysicalDevice, h264_profile_idc u32,
	requested DecodeOutputMode) bool {
	flags := gpu_h264_decode_capability_flags(gpu, h264_profile_idc) or { return false }
	supports_coincident := (flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_coincide)) != 0
	supports_distinct := (flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_distinct)) != 0
	select_decode_output_mode(requested, supports_coincident, supports_distinct) or { return false }
	return true
}

fn gpu_h264_output_mode_names(gpu vk.PhysicalDevice, h264_profile_idc u32) string {
	flags := gpu_h264_decode_capability_flags(gpu, h264_profile_idc) or { return 'none' }
	mut modes := []string{}
	if (flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_coincide)) != 0 {
		modes << 'coincident'
	}
	if (flags & vk.VideoDecodeCapabilityFlagsKHR(vk.VideoDecodeCapabilityFlagBitsKHR.dpb_and_output_distinct)) != 0 {
		modes << 'distinct'
	}
	return if modes.len == 0 { 'none' } else { modes.join(', ') }
}

fn (mut ctx DeviceContext) initialize_swapchain(window_p &glfw.Window, desired_format vk.Format) bool {
	return ctx.swapchain.initialize(window_p, desired_format)
}

fn (ctx DeviceContext) submit(queue_type QueueType, mut p_submit_info vk.SubmitInfo, mut wait_fence vk.Fence) {
	mut queue := match queue_type {
		.graphics { ctx.graphics_queue }
		.video_decode { ctx.video_decode_queue }
	}

	vk.queue_submit(queue, 1, p_submit_info, wait_fence)
}

fn (mut ctx DeviceContext) present(wait_semaphores []vk.Semaphore) vk.Result {
	mut handle := ctx.swapchain.get_handle()
	mut index := ctx.swapchain.get_current_index()
	mut present := vk.PresentInfoKHR{
		waitSemaphoreCount: u32(wait_semaphores.len)
		pWaitSemaphores:    wait_semaphores.data
		swapchainCount:     1
		pSwapchains:        &handle
		pImageIndices:      &index
		pResults:           unsafe { nil }
	}
	result := vk.queue_present_khr(ctx.graphics_queue, &present)
	vk.queue_wait_idle(ctx.graphics_queue)
	return result
}

fn (ctx DeviceContext) get_queue(type QueueType) vk.Queue {
	return match type {
		.graphics { ctx.graphics_queue }
		.video_decode { ctx.video_decode_queue }
	}
}

fn validation_supports_layer_settings() bool {
	layer := c'VK_LAYER_KHRONOS_validation'
	mut count := u32(0)
	mut count_only := unsafe { &vk.ExtensionProperties(nil) }
	if vk.enumerate_instance_extension_properties(layer, &count, mut count_only) != .success
		|| count == 0 {
		return false
	}
	mut extensions := []vk.ExtensionProperties{len: int(count)}
	mut properties := unsafe { &vk.ExtensionProperties(extensions.data) }
	if vk.enumerate_instance_extension_properties(layer, &count, mut properties) != .success {
		return false
	}
	return extensions[..int(count)].any(unsafe {
		cstring_to_vstring(&char(&it.extensionName[0])) == 'VK_EXT_layer_settings'
	})
}

fn (mut ctx DeviceContext) initialize_vk_instance() bool {
	if vk.initialize_loader() != vk.Result.success {
		panic('Could not initialize Vulkan loader')
	}
	// A null output pointer requests only the number of available extensions.
	mut no_extension_properties := unsafe { &vk.ExtensionProperties(nil) }
	mut instance_extension_count := u32(0)
	vk.enumerate_instance_extension_properties(unsafe { nil }, &instance_extension_count, mut
		no_extension_properties)
	mut instance_extensions := []vk.ExtensionProperties{len: int(instance_extension_count)}
	// Temporary variable to make data mutable
	mut instance_extensions_data := unsafe { &vk.ExtensionProperties(instance_extensions.data) }
	vk.enumerate_instance_extension_properties(unsafe { nil }, &instance_extension_count, mut
		instance_extensions_data)

	mut active_instance_extensions := []&u8{}
	mut glfw_required_count := u32(0)
	glfw_required_extension_names := glfw.get_required_instance_extensions(&glfw_required_count)
	for i in 0 .. glfw_required_count {
		active_instance_extensions << unsafe { glfw_required_extension_names[i] }
	}
	mut instance_extensions_required := [
		vk.khr_get_physical_device_properties_2_extension_name,
		vk.khr_get_surface_capabilities_2_extension_name,
	]
	$if debug ? {
		instance_extensions_required << vk.ext_debug_utils_extension_name
	}
	for i in 0 .. instance_extensions_required.len {
		active_instance_extensions << instance_extensions_required[i]
	}

	mut active_instance_layers := []&u8{}
	$if debug ? {
		active_instance_layers = [c'VK_LAYER_KHRONOS_validation']
	}

	mut configure_validation := false
	$if windows {
		requested_layers := os.getenv('VK_INSTANCE_LAYERS').split(';')
		if active_instance_layers.len > 0 || 'VK_LAYER_KHRONOS_validation' in requested_layers {
			configure_validation = validation_supports_layer_settings()
		}
		if configure_validation {
			active_instance_layers = [c'VK_LAYER_KHRONOS_validation']
			active_instance_extensions << vk.ext_layer_settings_extension_name
		}
	}

	mut app_info := vk.ApplicationInfo{
		pApplicationName: c'Example'
		pEngineName:      c'Example'
		engineVersion:    vk.api_version_1_3
		apiVersion:       vk.api_version_1_3
	}

	mut instance_create_info := vk.InstanceCreateInfo{
		pApplicationInfo:        &app_info
		enabledLayerCount:       u32(active_instance_layers.len)
		ppEnabledLayerNames:     &&u8(active_instance_layers.data)
		enabledExtensionCount:   u32(active_instance_extensions.len)
		ppEnabledExtensionNames: &&u8(active_instance_extensions.data)
	}
	mut debug_utils_create_info := vk.DebugUtilsMessengerCreateInfoEXT{}
	mut wrap_handles := vk.Bool32(vk._false)
	mut wrap_setting := vk.LayerSettingEXT{
		pLayerName:   c'VK_LAYER_KHRONOS_validation'
		pSettingName: c'unique_handles'
		type:         .bool32
		valueCount:   1
		pValues:      &wrap_handles
	}
	mut validation_settings := vk.LayerSettingsCreateInfoEXT{
		settingCount: 1
		pSettings:    &wrap_setting
	}
	$if debug ? {
		debug_utils_create_info = vk.DebugUtilsMessengerCreateInfoEXT{
			messageSeverity: vk.DebugUtilsMessageSeverityFlagsEXT(vk.DebugUtilsMessageSeverityFlagBitsEXT.error) | vk.DebugUtilsMessageSeverityFlagsEXT(vk.DebugUtilsMessageSeverityFlagBitsEXT.warning)
			messageType:     vk.DebugUtilsMessageTypeFlagsEXT(vk.DebugUtilsMessageTypeFlagBitsEXT.validation) | vk.DebugUtilsMessageTypeFlagsEXT(vk.DebugUtilsMessageTypeFlagBitsEXT.performance)
			pfnUserCallback: vulkan_debug_callback
		}
		instance_create_info.pNext = &debug_utils_create_info
	}
	if configure_validation {
		// On Windows, wrapped video handles can trigger a driver fault during
		// decode submission. Leave core and synchronization checks available.
		validation_settings.pNext = instance_create_info.pNext
		instance_create_info.pNext = &validation_settings
	}
	res := vk.create_instance(&instance_create_info, unsafe { nil }, &ctx.vk_instance)
	if res != .success {
		panic('Could not create vkInstance')
	}
	vk.load_instance_commands(ctx.vk_instance)
	$if debug ? {
		resdbg := vk.create_debug_utils_messenger_ext(ctx.vk_instance, &debug_utils_create_info,
			unsafe { nil }, &ctx.vk_debug_utils)
		if resdbg != vk.Result.success {
			panic('Could not create DebugUtilsMessengerEXT')
		}
	}
	return true
}

fn (mut ctx DeviceContext) enumerate_gpus() {
	mut gpu_count := u32(0)
	// Request the device count before allocating the output storage.
	devices_count_only := unsafe { &vk.PhysicalDevice(nil) }
	vk.enumerate_physical_devices(ctx.vk_instance, &gpu_count, devices_count_only)
	int_gpu_count := int(gpu_count)
	ctx.gpus = unsafe { []vk.PhysicalDevice{len: int_gpu_count} }
	vk.enumerate_physical_devices(ctx.vk_instance, &gpu_count, ctx.gpus.data)
}

fn (ctx DeviceContext) get_gpu_current() vk.PhysicalDevice {
	assert ctx.gpus.len > ctx.use_gpu_index && !isnil(ctx.gpus[ctx.use_gpu_index])
	return ctx.gpus[ctx.use_gpu_index]
}

fn (ctx DeviceContext) get_vk_device() vk.Device {
	return ctx.vk_device
}

fn (ctx DeviceContext) wait_for_idle() {
	vk.queue_wait_idle(ctx.graphics_queue)
	vk.queue_wait_idle(ctx.video_decode_queue)
}

fn (ctx DeviceContext) get_decoder_queue_family_index() u32 {
	return ctx.video_decode_family
}
