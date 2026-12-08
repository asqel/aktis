#include "client.h"

int upload_gpu_all_map() {
	const size_t total_chunk = render.render_distance * render.render_distance * render.render_distance;
	const size_t bytes_per_chunk = (size_t)CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE * sizeof(uint16_t);

	SDL_GPUTransferBufferCreateInfo b_tbci = {0};
	b_tbci.usage = SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD;
	b_tbci.size = (uint32_t)(total_chunk * bytes_per_chunk);

	SDL_GPUTransferBuffer *blocks_transfer_buffer = SDL_CreateGPUTransferBuffer(render.dev, &b_tbci);

	SDL_GPUTransferBufferCreateInfo c_tbci = {0};
	c_tbci.usage = SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD;
	c_tbci.size = (uint32_t)(total_chunk * sizeof(uint16_t));

	SDL_GPUTransferBuffer *chunks_transfer_buffer = SDL_CreateGPUTransferBuffer(render.dev, &c_tbci);

	if (!blocks_transfer_buffer || !chunks_transfer_buffer) {
		SDL_Log("SDL_CreateGPUTransferBuffer, error: %s", SDL_GetError());
		return 0;
	}
	uint16_t *blocks_ptr = SDL_MapGPUTransferBuffer(render.dev, blocks_transfer_buffer, false);
	uint16_t *chunks_ptr = SDL_MapGPUTransferBuffer(render.dev, chunks_transfer_buffer, false);
	if (!blocks_ptr || !chunks_ptr) {
		SDL_Log("upload_gpu_map: map: %s", SDL_GetError());
		SDL_ReleaseGPUTransferBuffer(render.dev, blocks_transfer_buffer);
		return 0;
	}
	
	uint16_t chunks = 0;
	uint32_t offest = 0;
	for (int y = 0; y < (int)render.render_distance; y++) {
		for (int z = 0; z < (int)render.render_distance; z++) {
			for (int x = 0; x < (int)render.render_distance; x++) {
				int real_x = x + render.cam.x / CHUNK_SIZE - render.render_distance / 2;
				int real_y = y + render.cam.y / CHUNK_SIZE - render.render_distance / 2;
				int real_z = z + render.cam.z / CHUNK_SIZE - render.render_distance / 2;

				if (real_x >= 0 && real_y >= 0 && real_z >= 0
					&& real_x < clt.world.width && real_y < clt.world.height &&  real_z < clt.world.width
					&& clt.world.chunks[real_x + real_z * clt.world.width + real_y * clt.world.width * clt.world.width].blocks) {
				
					memcpy(&chunks_ptr[offest], &chunks, sizeof(uint16_t));
					memcpy(&blocks_ptr[chunks * 4096], *(clt.world.chunks[real_x + real_z * clt.world.width + real_y * clt.world.width * clt.world.width].blocks), bytes_per_chunk);
					chunks++;
				}
				else
					memset(&chunks_ptr[offest], 0xff, sizeof(uint16_t));
				offest++;
			}
		}
	}
	//for (size_t i = 0; i < total_chunk; i++) {
	//	if (i < clt.world.width * clt.world.width * clt.world.height && clt.world.chunks[i].blocks) {
	//		memcpy(&chunks_ptr[i], &chunks, sizeof(uint16_t));
	//		memcpy(&blocks_ptr[chunks * 4096], *(clt.world.chunks[i].blocks), bytes_per_chunk);
	//		chunks++;
	//	}
	//	else
	//		memset(&chunks_ptr[i], 0xff, sizeof(uint16_t));
	//}
	
	SDL_UnmapGPUTransferBuffer(render.dev, blocks_transfer_buffer);
	SDL_UnmapGPUTransferBuffer(render.dev, chunks_transfer_buffer);



	SDL_GPUCommandBuffer *cmd  = SDL_AcquireGPUCommandBuffer(render.dev);
	SDL_GPUCopyPass *copy = SDL_BeginGPUCopyPass(cmd);


	SDL_GPUTransferBufferLocation src = {
		.transfer_buffer = blocks_transfer_buffer,
		.offset = 0,
	};
	SDL_GPUBufferRegion dst = {
		.buffer = render.blocks_buffer,
		.offset = 0,
		.size = (uint32_t)(total_chunk * bytes_per_chunk),
	};
	SDL_UploadToGPUBuffer(copy, &src, &dst, false);


	src = (SDL_GPUTransferBufferLocation){
		.transfer_buffer = chunks_transfer_buffer,
		.offset = 0,
	};
	dst = (SDL_GPUBufferRegion){
		.buffer = render.chunks_buffer,
		.offset = 0,
		.size = (uint32_t)(total_chunk * sizeof(uint16_t)),
	};
	SDL_UploadToGPUBuffer(copy, &src, &dst, false);


	SDL_EndGPUCopyPass(copy);
	SDL_SubmitGPUCommandBuffer(cmd);


	SDL_WaitForGPUIdle(render.dev);
	SDL_ReleaseGPUTransferBuffer(render.dev, blocks_transfer_buffer);
	SDL_ReleaseGPUTransferBuffer(render.dev, chunks_transfer_buffer);
	
	return 1;
}

int update_gpu_map() {
	if (clt.world.dirty) {
		const size_t total_chunk = render.render_distance * render.render_distance * render.render_distance;
		const size_t bytes_per_chunk = (size_t)CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE * sizeof(uint16_t);
	
		SDL_GPUCommandBuffer *cmd  = SDL_AcquireGPUCommandBuffer(render.dev);
		SDL_GPUCopyPass *copy = SDL_BeginGPUCopyPass(cmd);
		for (size_t i = 0; i < total_chunk; i++) {
			if (clt.world.chunks[i].dirty){
				uint8_t *ptr = SDL_MapGPUTransferBuffer(render.dev, render.blocks_transfer_buffer, true);

				if (clt.world.chunks[i].blocks)
					SDL_memcpy(ptr, *clt.world.chunks[i].blocks, bytes_per_chunk);
				else
					SDL_memset(ptr, 0, bytes_per_chunk);
				
				SDL_GPUTransferBufferLocation src;
				src.transfer_buffer = render.blocks_transfer_buffer;
				src.offset = 0;

				SDL_GPUBufferRegion dst = {
					.buffer = render.blocks_buffer,
					.offset = bytes_per_chunk * i,
					.size = (Uint32)bytes_per_chunk,
				};

				SDL_UploadToGPUBuffer(copy, &src, &dst, false);
				clt.world.chunks[i].dirty = 0;
			}
		}
		clt.world.dirty = 0;
		SDL_EndGPUCopyPass(copy);
		SDL_SubmitGPUCommandBuffer(cmd);
	
		SDL_WaitForGPUIdle(render.dev);
	}
	return 0;
}