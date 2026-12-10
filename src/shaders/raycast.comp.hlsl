#define TILE_SIZE 32
#define EPSILON (0.00001f)
#define INF (1e30f)

struct Cam {
	float4 pos;
	float4 fwd;
	float4 right;
	float4 up;
	float2 A;
	float2 B;
	uint render_distance;
};

struct ray_t {
	float4 origin;
	float4 pixel;
	float dir_x;
	float dir_y;
	float dir_z;
	float x_percent;
	float y_percent;
	float dist;
	float real_dist;
	int has_hit;
	int side;
	uint id;
};

struct AABB_t {
	float4 min_co;
	float4 max_co;
};

#define TEX_SIZE 32

#define BLOCK_MODEL_IS_CUSTOM ((uint)1 << 24)
#define BLOCK_MODEL_HAS_6_SIDE ((uint)1 << 25)
#define BLOCK_MODEL_IS_MIRROR ((uint)1 << 26)
#define BLOCK_MODEL_TEX_X_SHIFT (12)
#define BLOCK_MODEL_TEX_Y_SHIFT (0)
#define BLOCK_MODEL_TEX_MASK (0b111111111111)

struct block_model_t {
	uint flags;
	uint aabb_min;
	uint aabb_max;
};

// t = read only: space0
// u = write only: space1
// b: uniform: space2

// !TODO maybe add ifdef for the vks

[[vk::binding(0, 0)]]
Texture2D<float4> atlas : register(t0, space0);

[[vk::binding(1, 0)]]
StructuredBuffer<block_model_t> block_models : register(t1, space0);

[[vk::binding(2, 0)]]
StructuredBuffer<uint> blocks: register(t2, space0); // list of u16*

[[vk::binding(3, 0)]]
StructuredBuffer<uint> chunks: register(t3, space0); // list of u16* points to blocks * 16 * 16 * 16



[[vk::binding(0, 1), vk::image_format("rgba8")]]
RWTexture2D<float4> outImage : register(u0, space1);

[[vk::binding(0, 2)]]
ConstantBuffer<Cam> cam : register(b0, space2);

uint get_block_at(int3 c) {
	if (c.x < 0 || c.y < 0 || c.z < 0)
		return 0;
	int3 ch = c >> 4;
	ch += cam.render_distance / 2;
	if (ch.x >= cam.render_distance || ch.y >= cam.render_distance || ch.z >= cam.render_distance)
        return 0;
	//if (ch.x > 0 || ch.y > 0 || ch.z > 0)
	//	return 0;
	int3 l = c & 15;

	uint chunkIdx = ch.y * cam.render_distance * cam.render_distance + ch.z * cam.render_distance + ch.x;
	uint block_start = chunks[chunkIdx >> 1];
	if (chunkIdx & 1)
		block_start >>= 16;
	block_start &= 0xffff;
	if (block_start == 0xffff)
		return 0;
	
	uint local = (l.y << 8) | (l.z << 4) | l.x;
	uint block = blocks[(block_start * 4096)/2 + (local >> 1)];
	if (local & 1)
		block >>= 16;
	block &= 0xffff;
	return block;
}

static bool get_aabb_hit(inout ray_t ray, int side, uint id, int3 map_co, AABB_t hitbox) {
	float3 box_min = float3(map_co) + hitbox.min_co.xyz;
	float3 box_max = float3(map_co) + hitbox.max_co.xyz;

	float3 origin = ray.origin.xyz;
	float3 dir = float3(ray.dir_x, ray.dir_y, ray.dir_z);

	float3 inv_dir = 1.0 / dir;

	float3 t1 = (box_min - origin) * inv_dir;
	float3 t2 = (box_max - origin) * inv_dir;

	float3 t_min = min(t1, t2);
	float3 t_max = max(t1, t2);

	float t_enter = max(max(t_min.x, t_min.y), t_min.z);
	float t_exit  = min(min(t_max.x, t_max.y), t_max.z);

	if (t_enter > t_exit || t_exit < 0.0)
		return false;

	float hit_dist = (t_enter >= 0.0) ? t_enter : t_exit;

	if (hit_dist < ray.dist - EPSILON)
		return false;

	float3 normal;

	if (t_enter >= 0.0) {
		if (t_min.x >= t_min.y && t_min.x >= t_min.z)
			normal = float3((ray.dir_x > 0) ? (-1) : (1), 0, 0);
		else if (t_min.y >= t_min.z)
			normal = float3(0, (ray.dir_y > 0) ? (-1) : (1), 0);
		else
			normal = float3(0, 0, (ray.dir_z > 0) ? (-1) : (1));
	}
	else {
		if (t_max.x <= t_max.y && t_max.x <= t_max.z)
			normal = float3(ray.dir_x > 0 ? 1 : -1, 0, 0);
		else if (t_max.y <= t_max.z)
			normal = float3(0, ray.dir_y > 0 ? 1 : -1, 0);
		else
			normal = float3(0, 0, ray.dir_z > 0 ? 1 : -1);
	}

	float3 hit_pos = origin + dir * hit_dist;
	float3 local = hit_pos - float3(map_co);

	if (abs(normal.x) > 0.5) {
		ray.x_percent = local.z;
		ray.y_percent = local.y;
		ray.side = 0;

		if (normal.x < 0)
			ray.x_percent = 1.0 - ray.x_percent;
	}
	else if (abs(normal.y) > 0.5) {
		ray.x_percent = local.x;
		ray.y_percent = local.z;
		ray.side = 1;

		if (normal.y < 0) {
			ray.x_percent = 1.0 - ray.x_percent;
			ray.y_percent = 1.0 - ray.y_percent;
		}
	}
	else {
		ray.x_percent = local.x;
		ray.y_percent = local.y;
		ray.side = 2;

		if (normal.z > 0)
			ray.x_percent = 1.0 - ray.x_percent;
	}

	ray.has_hit = 1;
	ray.dist = hit_dist;
	ray.id = id;

	return true;
}


static void get_full_hit(inout ray_t ray, int side, uint id, int3 map_co) {
	if (side == 0) {
		ray.x_percent = ray.origin.z + ray.dir_z * ray.dist - map_co.z;
		ray.y_percent = ray.origin.y + ray.dir_y * ray.dist - map_co.y;
		if (ray.dir_x < 0) // this is normal (opposing face must rotate when player rotate)
			ray.x_percent = 1 - ray.x_percent;
		// hit  west east
	}
	else if (side == 1) {
		ray.x_percent = ray.origin.x + ray.dir_x * ray.dist - map_co.x;
		ray.y_percent = ray.origin.z + ray.dir_z * ray.dist - map_co.z;
		if (ray.dir_y > 0) { // this i dont know
			ray.x_percent = 1 - ray.x_percent;
			ray.y_percent = 1 - ray.y_percent;
		}
		// hit up bot
	}
	else {
		ray.x_percent = ray.origin.x + ray.dir_x * ray.dist - map_co.x;
		ray.y_percent = ray.origin.y + ray.dir_y * ray.dist - map_co.y;
		if (ray.dir_z > 0) // this is also normal (yes for z it's > 0 i dont know why)
			ray.x_percent = 1 - ray.x_percent;
		// hit north south
	}
	ray.has_hit = 1;
	ray.side = side;
	ray.id = id;
	return;
}

void rotate_AABB_Y(inout AABB_t aabb, int angle) {
    float3 center = (aabb.min_co.xyz + aabb.max_co.xyz) * 0.5;
    float3 half_size = (aabb.max_co.xyz - aabb.min_co.xyz) * 0.5;

    float3 offset = center - 0.5;

    if (angle == 1)
    {
        center.x = 0.5 + offset.z;
        center.z = 0.5 - offset.x;
        half_size.xz = half_size.zx;
    }
    else if (angle == 2)
    {
        center.xz = 0.5 - offset.xz;
    }
    else if (angle == 3)
    {
        center.x = 0.5 - offset.z;
        center.z = 0.5 + offset.x;
        half_size.xz = half_size.zx;
    }

    aabb.min_co.xyz = center - half_size;
    aabb.max_co.xyz = center + half_size;
}

void flip_up_aabb(inout AABB_t aabb) {
	float4 old_min = aabb.min_co;
	aabb.min_co = 1 - aabb.max_co;
	aabb.max_co = 1 - old_min;
}

static bool collide(inout ray_t ray, int side, uint id, int map_x, int map_y, int map_z) {
	int3 map_co = int3(map_x, map_y, map_z);
	uint rots = id >> 12;
	id &= 4095;

	block_model_t model = block_models[id];
	if (!(model.flags & BLOCK_MODEL_IS_CUSTOM)) {
		get_full_hit(ray, side, id, map_co);
		return true;
	}

	AABB_t hitbox;
	hitbox.min_co = float4(
		(model.aabb_min & 0xff) * (1.0 / 0xff),
		((model.aabb_min >> 8) & 0xff) * (1.0 /  0xff),
		((model.aabb_min >> 16) & 0xff) * (1.0 /  0xff),
		0
	);
	hitbox.max_co = float4(
		(model.aabb_max & 0xff) * (1.0 / 0xff),
		((model.aabb_max >> 8) & 0xff) * (1.0 /  0xff),
		((model.aabb_max >> 16) & 0xff) * (1.0 /  0xff),
		0
	);

	rotate_AABB_Y(hitbox, rots & 3);
	return get_aabb_hit(ray, side, id, map_co, hitbox);
}

float4 get_pixel_from_id(inout ray_t ray) {
	uint id = ray.id;
	uint rots = id >> 12;
	id &= 4095;

	block_model_t model = block_models[id];
	uint x = (model.flags >> BLOCK_MODEL_TEX_X_SHIFT) & BLOCK_MODEL_TEX_MASK;
	uint y = (model.flags >> BLOCK_MODEL_TEX_Y_SHIFT) & BLOCK_MODEL_TEX_MASK;
	
	int2 origin = int2(x, y) * TEX_SIZE;
	
	float2 uv = saturate(float2(ray.x_percent, 1 - ray.y_percent));
	
	int2 pixel = min(
	    int2(uv * TILE_SIZE),
	    TILE_SIZE - 1
	);
	
	float4 texel = atlas.Load(int3(origin + pixel, 0));
	return texel;
}

static void cast_ray(inout ray_t ray, int map_x, int map_y, int map_z) {
	int step_x = (ray.dir_x > 0) ? (1) : (-1);
	int step_y = (ray.dir_y > 0) ? (1) : (-1);
	int step_z = (ray.dir_z > 0) ? (1) : (-1);

	float dir_x_fabs = abs(ray.dir_x);
	float dir_y_fabs = abs(ray.dir_y);
	float dir_z_fabs = abs(ray.dir_z);

	float delta_x = (dir_x_fabs < EPSILON) ? (INF) : (1 / dir_x_fabs);
	float delta_y = (dir_y_fabs < EPSILON) ? (INF) : (1 / dir_y_fabs);
	float delta_z = (dir_z_fabs < EPSILON) ? (INF) : (1 / dir_z_fabs);

	float max_x = (ray.dir_x < 0) ? (ray.origin.x - map_x) : (map_x + 1 - ray.origin.x);
	max_x *= delta_x;

	float max_y = (ray.dir_y < 0) ? (ray.origin.y - map_y) : (map_y + 1 - ray.origin.y);
	max_y *= delta_y;

	float max_z = (ray.dir_z < 0) ? (ray.origin.z - map_z) : (map_z + 1 - ray.origin.z);
	max_z *= delta_z;

	int side = 0;

	uint render_distance = 125;
	uint last_hit = (-1);
	while (ray.real_dist < render_distance) {
		ray.real_dist++;
		uint block = get_block_at(int3(map_x, map_y, map_z));
		float old_dist = ray.dist;
		if (block != 0 && collide(ray, side, block, map_x, map_y, map_z)) {
			float4 color = get_pixel_from_id(ray);
			if (block_models[block].flags & BLOCK_MODEL_IS_MIRROR) {
				if (ray.pixel.a >= 0.9999)
					break;
				ray.pixel.rgb += color.rgb * color.a * (1 - ray.pixel.a);
				ray.pixel.a += color.a * (1 - ray.pixel.a);
				float3 dir = float3(ray.dir_x, ray.dir_y, ray.dir_z);

				float3 normal = float3(0, 0, 0);
				if (side == 0)
					normal.x = (ray.dir_x <= 0) ? (1) : (-1);
				else if (side == 1)
					normal.y = (ray.dir_y <= 0) ? (1) : (-1);
				else
					normal.z = (ray.dir_z <= 0) ? (1) : (-1);

				float3 hitpoint = ray.origin.xyz + dir * ray.dist;
				dir = reflect(dir, normal);
				ray.origin = float4(hitpoint + dir * 0.001, 1);
				map_x = (int)floor(ray.origin.x);
				map_y = (int)floor(ray.origin.y);
				map_z = (int)floor(ray.origin.z);
				ray.dir_x = dir.x;
				ray.dir_y = dir.y;
				ray.dir_z = dir.z;
				ray.dist = 0;
				step_x = (ray.dir_x > 0) ? (1) : (-1);
				step_y = (ray.dir_y > 0) ? (1) : (-1);
				step_z = (ray.dir_z > 0) ? (1) : (-1);

				dir_x_fabs = abs(ray.dir_x);
				dir_y_fabs = abs(ray.dir_y);
				dir_z_fabs = abs(ray.dir_z);

				delta_x = (dir_x_fabs < EPSILON) ? (INF) : (1 / dir_x_fabs);
				delta_y = (dir_y_fabs < EPSILON) ? (INF) : (1 / dir_y_fabs);
				delta_z = (dir_z_fabs < EPSILON) ? (INF) : (1 / dir_z_fabs);

				max_x = (ray.dir_x < 0) ? (ray.origin.x - map_x) : (map_x + 1 - ray.origin.x);
				max_x *= delta_x;

				max_y = (ray.dir_y < 0) ? (ray.origin.y - map_y) : (map_y + 1 - ray.origin.y);
				max_y *= delta_y;

				max_z = (ray.dir_z < 0) ? (ray.origin.z - map_z) : (map_z + 1 - ray.origin.z);
				max_z *= delta_z;

				side = 0;

				last_hit = (-1);
				continue;
				
			}
			if (last_hit != ray.id) {
				ray.pixel.rgb += color.rgb * color.a * (1 - ray.pixel.a);
				ray.pixel.a += color.a * (1 - ray.pixel.a);
				if (ray.pixel.a >= 0.999)
					break;
				ray.dist = old_dist;
			}
			last_hit = ray.id;
		}
		else
			last_hit = -1;

		if (max_x < max_y && max_x < max_z) {
			ray.dist = max_x;
			max_x += delta_x;
			map_x += step_x;
			side = 0;
		}
		else if (max_y < max_z) {
			ray.dist = max_y;
			max_y += delta_y;
			map_y += step_y;
			side = 1;
		}
		else {
			ray.dist = max_z;
			max_z += delta_z;
			map_z += step_z;
			side = 2;
		}
		if (ray.dist > render_distance)
			break;
	}
}

[numthreads(8, 8, 1)]
void main(uint3 tid : SV_DispatchThreadID)
{
	uint atlas_width;
	uint atlas_height;
	atlas.GetDimensions(atlas_width, atlas_height);
	int tilesX = atlas_width / TILE_SIZE;

	int2 px = int2(tid.xy);

	uint out_width;
	uint out_height;
	outImage.GetDimensions(out_width, out_height);

	if (px.x >= out_width || px.y >= out_height)
		return;

	int map_x = (int)floor(cam.pos.x);
	int map_y = (int)floor(cam.pos.y);
	int map_z = (int)floor(cam.pos.z);

	float sx = cam.A.x * px.x + cam.B.x;
	float sy = cam.A.y * px.y + cam.B.y;

	ray_t ray;
	ray.dist = 0;
	ray.pixel = float4(0, 0, 0, 0);
	ray.dir_x = cam.fwd.x + cam.right.x * sx + cam.up.x * sy;
	ray.dir_y = (cam.fwd.y + cam.right.y * sx + cam.up.y * sy);
	ray.dir_z = cam.fwd.z + cam.right.z * sx + cam.up.z * sy;
	ray.real_dist = 0;
	ray.origin = cam.pos;


	ray.has_hit = 0;

	cast_ray(ray, map_x, map_y, map_z);

	if (ray.has_hit || 1)
		outImage[uint2(px)] = ray.pixel;
	else {
		float3 dir = float3(ray.dir_x, ray.dir_y, ray.dir_z);
		dir = normalize(dir);

float2 uv;
int face;

if (abs(dir.x) >= abs(dir.y) && abs(dir.x) >= abs(dir.z))
{
    face = dir.x > 0 ? 0 : 1;
    uv = dir.yz / abs(dir.x);
	uv = uv.yx;
}
else if (abs(dir.y) >= abs(dir.x) && abs(dir.y) >= abs(dir.z))
{
    face = dir.y > 0 ? 2 : 3;
    uv = dir.xz / abs(dir.y);
}
else
{
    face = dir.z > 0 ? 4 : 5;
    uv = dir.xy / abs(dir.z);
}
float2 percent = uv * 0.5 + 0.5;

	int2 origin = int2(1, 0) * TEX_SIZE;
	
	int2 pixel = min(
	    int2(saturate(percent) * TILE_SIZE),
	    TILE_SIZE - 1
	);
	
	float4 texel = atlas.Load(int3(origin + pixel, 0));
outImage[uint2(px)] = texel;
		//float x_percent = 0;
		//float y_percent = 0;
		//if (ray.dir_x > ray.dir_z && ray.dir_x > ray.dir_y) {
		//	x_percent = ray.dir_z / 2;		
		//	y_percent = ray.dir_y / 2;		
		//}
		//if ((x_percent < 0.5 && 0.5 < y_percent) || (x_percent > 0.5 && y_percent > 0.5))
		//	outImage[uint2(px)] = float4(1, 1, 0, 1);
		//else
		//	outImage[uint2(px)] = 0;
	}
	//if (ray.has_hit == 1) {
	//	block_model_t model = block_models[ray.id];
	//	uint x = (model.flags >> BLOCK_MODEL_TEX_X_SHIFT) & BLOCK_MODEL_TEX_MASK;
	//	uint y = (model.flags >> BLOCK_MODEL_TEX_Y_SHIFT) & BLOCK_MODEL_TEX_MASK;
	//	
	//	int2 origin = int2(x, y);
	//	
	//	float2 uv = saturate(float2(ray.x_percent, ray.y_percent));
	//	
	//	int2 pixel = min(
	//	    int2(uv * TILE_SIZE),
	//	    TILE_SIZE - 1
	//	);
	//	
	//	float4 texel = atlas.Load(int3(origin + pixel, 0));
	//}
	//else {
	//	outImage[uint2(px)] = float4(0.0, 0.0, 0.0, 0.0);
	//}
}
