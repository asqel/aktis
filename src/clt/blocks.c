#include "client.h"
#include <stdarg.h>

block_model_t block_models[4096] = {0};
uint32_t block_count = 0;

void set_block_model_i(uint16_t id, uint8_t aabb[6]) {
	block_models[id].flags |= BLOCK_MODEL_IS_CUSTOM;
	memcpy(block_models[id].aabb, aabb, 6);
}

void set_block_model(uint16_t id, ...) {
	va_list lst;
	va_start(lst, id);

	float aabb[6] = {0};
	for (int i = 0; i < 6; i++) {
		aabb[i] = va_arg(lst, double);
		if (aabb[i] < 0.0 || aabb[i] > 1.0)
			SDL_Log("Warning: set_block_model: float value %f, #%d argument is not in [0, 1]\n", aabb[i], i);
	}

	set_block_model_i(id, (uint8_t[]){
		aabb[0] * 255,
		aabb[1] * 255,
		aabb[2] * 255,

		aabb[3] * 255,
		aabb[4] * 255,
		aabb[5] * 255,
	});
	va_end(lst);
}

void set_block_texture(uint16_t id, uint16_t x, uint16_t y, int has_6_side) {
	if (has_6_side)
		block_models[id].flags |= BLOCK_MODEL_HAS_6_SIDE;
	block_models[id].flags &= (~BLOCK_MODEL_TEX_MASK) << BLOCK_MODEL_TEX_X_SHIFT;
	block_models[id].flags &= (~BLOCK_MODEL_TEX_MASK) << BLOCK_MODEL_TEX_Y_SHIFT;

	block_models[id].flags |= ((uint32_t)x) << BLOCK_MODEL_TEX_X_SHIFT;
	block_models[id].flags |= ((uint32_t)y) << BLOCK_MODEL_TEX_Y_SHIFT;
}

void init_blocks() {
	//set_block_model(5, (uint8_t[]){0, 0, 0, 255, 255 / 2, 255});
	set_block_texture(1, 1, 0, 0);
	set_block_texture(2, 2, 0, 0);
	set_block_texture(5, 2, 0, 0);
	set_block_model(2, 0.0, 0.0, 0.4, 1.0, 1.0, 1.0);
	set_block_model(2, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0/32);

	set_block_texture(3, 1, 0, 0);
	set_block_texture(4, 1, 0, 0);
	set_block_model_i(3, (uint8_t[]){0, 0, 0, 255, 255 / 2, 255});
	set_block_model_i(4, (uint8_t[]){0, 0, 0, 255, 255 / 2+1, 255});
	block_count = 10;

	set_block_texture(6, 2, 0, 0);
	set_block_texture(7, 3, 0, 0);
	set_block_texture(8, 2, 1, 0);
	set_block_texture(9, 3, 1, 0);
}
