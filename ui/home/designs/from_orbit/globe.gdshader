shader_type canvas_item;
// From Orbit: the planet as a pixel-art globe. Orthographic sphere over an equirectangular surface
// map (made by the real world generator, see planet_map.gd), cel-shaded by a top-left sun with a
// hue-shifted terminator, two drifting cloud layers with cast shadows, lake glints, a colony beacon,
// a bold ink outline and a banded atmosphere halo. Everything is computed per ART pixel (art_px
// across the rect), so it stays crisp at any integer UI scale.

uniform sampler2D surface : filter_nearest, repeat_enable;
uniform sampler2D clouds : filter_linear, repeat_enable;   // smooth field, cut into crisp cel tones below
uniform float art_px = 280.0;        // rect width in art px (rect is square)
uniform float radius = 128.0;        // globe radius in art px
uniform float spin = 0.0;            // surface turns (0..1)
uniform float cloud_a = 0.0;         // cloud layer turns
uniform float cloud_b = 0.0;
uniform vec3 sun_dir = vec3(-0.8, 0.35, 0.45);   // view space: x right, y up, z toward the viewer
uniform float tilt = 0.32;           // north pole tipped toward the viewer (rad)
uniform float roll = -0.18;          // axis roll in the screen plane (rad)
uniform float reveal = 0.0;          // 0 = silhouette only, 1 = full surface (dithered dissolve)
uniform float pulse = 0.0;           // beacon pulse 0..1
uniform vec2 beacon = vec2(0.3, 0.1);   // (longitude turns, latitude -1..1 south positive)

uniform vec4 ink : source_color = vec4(0.114, 0.09, 0.157, 1.0);
uniform vec4 atmo : source_color = vec4(0.337, 0.702, 0.812, 1.0);
uniform vec4 atmo_hi : source_color = vec4(0.659, 0.902, 0.894, 1.0);
uniform vec4 day_tint : source_color = vec4(1.0, 0.965, 0.902, 1.0);
uniform vec4 dusk_tint : source_color = vec4(1.0, 0.69, 0.478, 1.0);
uniform vec4 night_tint : source_color = vec4(0.29, 0.353, 0.604, 1.0);
uniform vec4 cloud_hi : source_color = vec4(1.0, 0.973, 0.918, 1.0);
uniform vec4 cloud_lo : source_color = vec4(0.749, 0.878, 0.941, 1.0);
uniform vec4 shadow_col : source_color = vec4(0.16, 0.09, 0.24, 1.0);
uniform vec4 silhouette : source_color = vec4(0.165, 0.149, 0.22, 1.0);
uniform vec4 ember : source_color = vec4(1.0, 0.604, 0.235, 1.0);
uniform vec4 glint : source_color = vec4(1.0, 0.973, 0.918, 1.0);

const float B[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

float bayer(vec2 a) {
	ivec2 i = ivec2(mod(a, 4.0));
	return (B[i.y * 4 + i.x] + 0.5) / 16.0;
}

// Cel band for a light value (dithered on the band edges): 0 night .. 4 full day.
float band(float l, float d) {
	l += (d - 0.5) * 0.07;
	if (l > 0.34) return 4.0;
	if (l > 0.12) return 3.0;
	if (l > -0.02) return 2.0;
	if (l > -0.16) return 1.0;
	return 0.0;
}

vec3 light_col(vec3 c, float b) {
	if (b > 3.5) return c * day_tint.rgb;
	if (b > 2.5) return c * mix(day_tint.rgb, dusk_tint.rgb, 0.35) * 0.86;
	if (b > 1.5) return c * dusk_tint.rgb * 0.6 + shadow_col.rgb * 0.08;
	if (b > 0.5) return c * night_tint.rgb * 0.55 + night_tint.rgb * 0.04;
	return c * night_tint.rgb * 0.4 + night_tint.rgb * 0.03;
}

void fragment() {
	vec2 a = floor(UV * art_px);                 // art pixel
	vec2 q = a + 0.5 - art_px * 0.5;             // from the centre, art px, y down
	float d = length(q);
	float dith = bayer(a);
	vec3 sun = normalize(sun_dir);
	vec4 o = vec4(0.0);
	if (d > radius) {
		// Ink outline (2 art px), then a banded atmosphere halo, brighter on the sun side.
		vec2 dir = q / d;
		float lit = dot(vec3(dir.x, -dir.y, 0.0), sun) * 0.5 + 0.5;   // 0 away .. 1 toward the sun
		float out_d = d - radius;
		if (out_d <= 2.0) {
			o = ink;
		} else {
			float reach = 3.0 + 9.0 * lit;
			float f = 1.0 - (out_d - 2.0) / reach;
			f += (dith - 0.5) * 0.22;
			if (f > 0.66) o = vec4(atmo_hi.rgb, 0.55 * lit + 0.1);
			else if (f > 0.33) o = vec4(atmo.rgb, 0.35 * lit + 0.05);
			else if (f > 0.0) o = vec4(atmo.rgb, 0.16 * lit);
		}
	} else {
		// Sphere normal in view space (y up), then into planet space (roll, tilt).
		vec2 p = q / radius;
		float cr = cos(roll); float sr = sin(roll);
		vec2 pr = vec2(p.x * cr - p.y * sr, p.x * sr + p.y * cr);
		float z = sqrt(max(0.0, 1.0 - dot(p, p)));
		vec3 nv = vec3(p.x, -p.y, z);
		vec3 n = vec3(pr.x, -pr.y, z);
		float ct = cos(tilt); float st = sin(tilt);
		vec3 np = vec3(n.x, n.y * ct + n.z * st, -n.y * st + n.z * ct);
		float lat = asin(clamp(np.y, -1.0, 1.0));
		float lon = atan(np.x, np.z);
		float v = 0.5 - lat / PI;
		float u = lon / (2.0 * PI);
		vec3 surf = texture(surface, vec2(u + spin, v)).rgb;
		bool water = surf.b > surf.g && surf.b > surf.r && surf.r < 0.5;
		// Clouds: two layers of the same seamless map (one flipped N-S), each turning at its own rate.
		float ca = texture(clouds, vec2(u + cloud_a, v)).r;
		float cb = texture(clouds, vec2(u + cloud_b + 0.37, 1.0 - v)).r * 0.92;
		float cov = max(ca, cb);
		// Shadow: the cloud cover a little toward the sun, so shadows fall away from the light.
		float sa = texture(clouds, vec2(u + cloud_a + 0.006, v - 0.012)).r;
		float sb = texture(clouds, vec2(u + cloud_b + 0.37 + 0.006, 1.0 - v + 0.012)).r * 0.92;
		float scov = max(sa, sb);
		float l = dot(nv, sun);
		float bd = band(l, dith);
		vec3 c = surf;
		if (scov > 0.5 && cov <= 0.42) c = mix(c, shadow_col.rgb, 0.38);
		// Lake glint near the sun's reflection.
		vec3 hv = normalize(sun + vec3(0.0, 0.0, 1.0));
		float spec = dot(nv, hv);
		if (water && bd > 3.5 && spec + (dith - 0.5) * 0.02 > 0.985) c = glint.rgb;
		else if (water && bd > 3.5 && spec > 0.955 && dith > 0.5) c = mix(c, glint.rgb, 0.45);
		// Silhouette before the map is ready: dissolve in by the ordered dither.
		if (dith > reveal) c = silhouette.rgb;
		c = light_col(c, bd);
		// Clouds over the ground, lit with the same bands (a touch brighter: they catch the light).
		if (cov > 0.42 && dith <= reveal) {
			vec3 cc = cov > 0.56 ? cloud_hi.rgb : cloud_lo.rgb;
			c = light_col(cc, band(l + 0.12, dith));
		} else if (cov > 0.36 && dith <= reveal && mod(a.x + a.y, 2.0) < 1.0) {
			c = mix(c, light_col(cloud_lo.rgb, bd), 0.5);
		}
		// Limb: a thin lit atmosphere rim on the day side, a deep rim on the night side.
		float rim = radius - d;
		if (rim < 2.5) {
			if (bd > 2.5) c = mix(c, atmo_hi.rgb, 0.5);
			else if (bd > 1.5) c = mix(c, dusk_tint.rgb, 0.35);
			else c = mix(c, ink.rgb, 0.35);
		}
		// Colony beacon: a warm light at the landing site; it glows when night falls on it.
		vec2 bl = vec2((beacon.x - spin) * 2.0 * PI, -beacon.y * PI * 0.5);
		vec3 bp = vec3(sin(bl.x) * cos(bl.y), sin(bl.y), cos(bl.x) * cos(bl.y));
		float ang = acos(clamp(dot(np, bp), -1.0, 1.0)) * radius;   // art px along the surface
		if (bp.z > -1.0 && dith <= reveal) {
			float night = 1.0 - clamp((l + 0.05) / 0.25, 0.0, 1.0);
			float core = 1.2 + 0.6 * night;
			if (ang < core) c = mix(c, mix(ember.rgb, glint.rgb, 0.45 * pulse), 0.75 + 0.25 * night);
			else if (ang < core + 1.6 && night > 0.2) c = mix(c, ember.rgb, (0.45 + 0.3 * pulse) * night);
			else if (ang < core + 3.5 + 2.0 * pulse && night > 0.2 && dith < 0.55) c = mix(c, ember.rgb, 0.28 * night);
		}
		o = vec4(c, 1.0);
	}
	COLOR = o;
}
