#include "client.h"
#include <math.h>

typedef struct {
	float pos[4];
	float fwd[4];
	float right[4];
	float up[4];
	float A[2];
	float B[2];
	uint32_t render_distance;
} camera_gpu_t;

typedef struct {
	float position[2];
	float size[2];
	float uvPosition[2];
	float uvSize[2];
	float screenSize[2];
	float _pad[2];
	float color[4];
} sprite_gpu_t;

int render_raycast(SDL_GPUCommandBuffer *cmd, GPUTexture_t *swap) {
	//update_gpu_map();

	const float fov = 70.f * (float)M_PI / 180.f;
	const float tanHalf = tanf(fov * 0.5f);
	const float aspect  = (float)render.raycast_width / (float)render.raycast_height;

	camera_gpu_t cam = {0};
	cam.pos[0] = render.cam.x;
	cam.pos[1] = render.cam.y;
	cam.pos[2] = render.cam.z;

	cam.fwd[0] = render.cam.forward_x;
	cam.fwd[1] = render.cam.forward_y;
	cam.fwd[2] = render.cam.forward_z;

	cam.right[0] = render.cam.right_x;
	cam.right[1] = render.cam.right_y;
	cam.right[2] = render.cam.right_z;

	cam.up[0] = -render.cam.pitch_sin * render.cam.yaw_cos;
	cam.up[1] = render.cam.pitch_cos;
	cam.up[2] = -render.cam.pitch_sin * render.cam.yaw_sin;

	cam.A[0] = 2.0 * aspect * tanHalf / render.raycast_width;
	cam.A[1] = -2.0 * tanHalf / render.raycast_height;
	cam.B[0] = aspect * tanHalf / render.raycast_width - aspect * tanHalf;
	cam.B[1] = -tanHalf / render.raycast_height + tanHalf;

	cam.render_distance = render.render_distance;

	SDL_PushGPUComputeUniformData(cmd, 0, &cam, sizeof(cam));

	SDL_GPUStorageTextureReadWriteBinding outBind = {0};
	outBind.texture = render.raycast_texture;
	outBind.cycle   = true;

	SDL_GPUComputePass *pass = SDL_BeginGPUComputePass(cmd, &outBind, 1, NULL, 0);
	SDL_BindGPUComputePipeline(pass, render.raycast_pipeline);

	SDL_BindGPUComputeStorageTextures(pass, 0, &render.atlas->tex, 1);
	SDL_BindGPUComputeStorageBuffers(pass, 0, &render.block_models_buffer, 1);
	
	SDL_BindGPUComputeStorageBuffers(pass, 1, &render.blocks_buffer, 1);
	SDL_BindGPUComputeStorageBuffers(pass, 2, &render.chunks_buffer, 1);

	SDL_DispatchGPUCompute(pass, (render.raycast_width + 7) / 8, (render.raycast_height + 7) / 8, 1);
	SDL_EndGPUComputePass(pass);

	
	float scale = SDL_min((float)swap->width / render.raycast_width, (float)swap->height  / render.raycast_height);

	SDL_GPUBlitInfo blit = {0};
	blit.source.texture	= render.raycast_texture;
	blit.source.w = render.raycast_width;
	blit.source.h = render.raycast_height;

	blit.destination.texture = swap->tex;
	blit.destination.w = render.raycast_width * scale;
	blit.destination.h = render.raycast_height * scale;

	blit.load_op = SDL_GPU_LOADOP_DONT_CARE;
	blit.filter = SDL_GPU_FILTER_NEAREST;

	blit.destination.x = swap->width / 2 - blit.destination.w / 2;
	blit.destination.y = swap->height / 2 - blit.destination.h / 2;
	SDL_BlitGPUTexture(cmd, &blit);
	return 0;
}

void render_texture(GPUTexture_t *texture, SDL_FRect *src, SDL_FRect *dest, uint32_t tint) {
	SDL_GPUCommandBuffer *cmd = render.gpu_cmd;
	GPUTexture_t *swap = &render.swap;
	SDL_GPUColorTargetInfo target_info = {0};
	target_info.texture = swap->tex;
	target_info.load_op = SDL_GPU_LOADOP_LOAD;
	target_info.store_op = SDL_GPU_STOREOP_STORE;

	SDL_GPURenderPass *render_pass = SDL_BeginGPURenderPass(cmd, &target_info, 1, NULL);
	if (!render_pass)
		SDL_Log("error render_pass, %s\n", SDL_GetError());

	sprite_gpu_t push = {0};
	push.position[0] = dest->x;
	push.position[1] = dest->y;
	push.size[0] = dest->w;
	push.size[1] = dest->h;

	push.uvPosition[0] = src->x / (float)texture->width;
	push.uvPosition[1] = src->y / (float)texture->height;
	push.uvSize[0] = src->w / texture->width;
	push.uvSize[1] = src->h / texture->height;
	push.screenSize[0] = swap->width;
	push.screenSize[1] = swap->height;
	push.color[0] = (tint & 0xff) / (float)0xff;
	push.color[1] = ((tint >> 8) & 0xff) / (float)0xff;
	push.color[2] = ((tint >> 16) & 0xff) / (float)0xff;
	push.color[3] = ((tint >> 24) & 0xff) / (float)0xff;

	SDL_BindGPUGraphicsPipeline(render_pass, render.img_pipeline);
	SDL_PushGPUVertexUniformData(cmd, 0, &push, sizeof(push));
	SDL_GPUTextureSamplerBinding binding = {
		.texture = texture->tex,
		.sampler = render.img_sampler
	};
	SDL_BindGPUFragmentSamplers(render_pass, 0, &binding, 1);
	SDL_DrawGPUPrimitives(render_pass, 6, 1, 0, 0);
	SDL_EndGPURenderPass(render_pass);
}

int render_start() {
	render.gpu_cmd = SDL_AcquireGPUCommandBuffer(render.dev);
	if (!SDL_WaitAndAcquireGPUSwapchainTexture(render.gpu_cmd, render.win, &render.swap.tex, &render.swap.width, &render.swap.height) || !render.swap.tex) {
		SDL_SubmitGPUCommandBuffer(render.gpu_cmd);
		return 1;
	}
	return 0;
	
}

void render_end() {
	if (!SDL_SubmitGPUCommandBuffer(render.gpu_cmd)) {
		SDL_Log("Submit : %s", SDL_GetError());
	}
}

int render_set_size(int width, int height) {
	if (width < 0 || height < 0)
		return 1;
	SDL_GPUTextureCreateInfo info = {0};
	info.type = SDL_GPU_TEXTURETYPE_2D;
	info.format = SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM;
	info.usage = SDL_GPU_TEXTUREUSAGE_COMPUTE_STORAGE_WRITE | SDL_GPU_TEXTUREUSAGE_SAMPLER;
	info.width = width;
	info.height = height;
	info.layer_count_or_depth = 1;
	info.num_levels = 1;
	SDL_GPUTexture *texture = SDL_CreateGPUTexture(render.dev, &info);
	if (!texture)
		return 1;
	
	SDL_ReleaseGPUTexture(render.dev, render.raycast_texture);
	render.raycast_texture = texture;
	render.raycast_width = width;
	render.raycast_height = height;
	return 0;
}
