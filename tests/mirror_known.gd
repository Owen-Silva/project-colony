extends RefCounted
## Lane mirror-audit: what a machine that has just loaded may hold otherwise than the host, and why that is all right.
## tests/test_mirror.gd turns red for any other name: then the new value has to be saved, or set again before the
## rules read it, or (only if the rules never see the difference) it gets its place here.

## [why, {file: names}]. "inner" = the small classes without a file of their own (the path finder's regions, lists).
const KNOWN := [
	["row files: what old rows left behind after the last row in use, or the same rows in another place", {
		"army.gd": "_foe _hb _slows _stx _sty ammo ammomax arm aware brk cdmax cls conc dmg down_t env_ranged_hit "
			+ "env_sight_pct face faction fat fired flags flank_t gx gy hitb hp hpf hpmax kind lod los_a los_b "
			+ "loyalty morale mvt pen ready rng run sight slot slots spd spe sps squad strc strh strv stuck supp "
			+ "swm target threat tk wait_t x xp y",
		"firms.gd": "_alive_sec _buckets _by_sec _names _si_house age_d cap_book cash_mark cell cons_since cost_d "
			+ "crew_n dir_arg dir_kind distress_d fin_since gov_bp in_pend int_d inv_in inv_out keep_q kind "
			+ "last_off level liq_h loss_bp loss_cause loss_d loss_q low_util_q owner_pool pay_d prod_acc prod_d "
			+ "prof_q prof_qa profit_ema proj proj_cause proj_lvl proj_val q_seen rate_mu razed ref_int ref_lab "
			+ "ref_mat ref_msales ref_price ref_sales refused_d rev_acc rev_d rev_qa rev_qr sales_ema serial "
			+ "sold_acc status tax_last tech_bp trait_eff trait_risk util_ema vacated vc_lab vc_mat vc_unit "
			+ "wage_c wage_mult want_c workers_c",
		"labor.gd": "em_wage",
		"orders_army.gd": "_ids _out _px _py _roles _sids any_queued bd bt cap fc ph q qfac qh ql sl sn st",
		"spatial.gd": "fcount ffb fhead fnxt fprv head nxt prv",
		"squads.gd": "auto faction food form front lead_t leader lod mid_x mid_y op otarget ox oy post_r post_x post_y "
			+ "rally_x rally_y rear_t span stance",
		"supply.gd": "_sq _tu amt away_t cap h_key h_kind req req_t",
		"walls.gd": "_slot flags hp key kind",
	}],
	["the sky for the soldiers: army.tick works it out from the clock and the weather table at the start of every army tick, before anything reads it (tests/test_sun_siege.gd)", {
		"army.gd": "_sun_hit_n _sun_n0 _sun_nlen _sun_sight_n _wx_lhit _wx_lsight _wx_lut_d _wx_tab env_sun env_wx",
	}],
	["an answer kept to save work: asked again it is worked out from saved things and comes out the same", {
		"arms_market.gd": "_idle_due _idle_n _mv _mv_n _of_due _of_n _rq_due _rq_n",
		"army.gd": "_avoid _dg_sea _dg_w _posts _sqft difficulty",
		"citizens.gd": "_bkind _bown _hh_of _kind_n",
		"civ_war.gd": "difficulty",
		"colony.gd": "_bld_epoch _bver _cap2 _cap_big2 _cap_crate2 _cap_key2 _fires2 _fires_key2 _ib2 _ib_key2 _gcand _op_n _opc _paths_left _quar _quar_key _reach_area_memo "
			+ "_reach_memo _wupg ocl ocl_ok wx_ap_gen wx_ap_home wx_ap_key wx_ap_out wx_quiet",
		"contracts.gd": "_bl",
		"deals.gd": "_rh",
		"explore.gd": "_ahi _akey _amir view_chunks",
		"government.gd": "_bres _g_of_r",
		"host_colony.gd": "_aidx _apass _away_par _bf _bf_key _commons _commons_far _fs_bid _fs_econ _fs_kind _fs_lv _fs_need "
			+ "_fs_set _fs_snap _fs_want",
		"inner": "adj army at b beds blk bsig cx cy edges epoch full gen id lab lblk lm lm_gc lz n sblk ser snap tab tab_at "
			+ "warm_calls warm_i",
		"letters.gd": "_cum",
		"los.gd": "_ca _cg _ck _gen",
		"officials.gd": "_dec_left _tc _tc_key",
		"orders_army.gd": "posted",
		"power.gd": "_c_ep _g_by networks",
		"supply.gd": "stamp",
		"town_solid.gd": "boxes",
		"trade.gd": "_sites _ver version",
		"transport.gd": "vessels",   # only _cum on a vessel: Vessel._cum_cached makes it from the saved pts and tpt
		"walls.gd": "_sorted_ver",   # compared with nav_version at every use (walls.gd), then sorted again
		"world.gd": "_cache _dep_cache _diff_by_chunk",
	}],
	["the same things in another order; the rules sort them, look one up, or only ask how many", {
		"army.gd": "occ",
		"civ_life.gd": "groups",
		"civs.gd": "civs",
		"colony.gd": "_by_id agents buildings roads",
		"colony_army.gd": "sol",
		"construction.gd": "_by_pid projects",
		"contracts.gd": "items",
		"creatures.gd": "list",
		"diplo.gd": "rows",
		"econ.gd": "cit_hand",
		"explore.gd": "_acell counts live masks",
		"hauling.gd": "by_owner chunks open",
		"letters.gd": "couriers",
		"notables.gd": "recs",
		"orders.gd": "areas by_agent free",
		"power.gd": "_cand _cb _g_nodes",
		"relations.gd": "bdmg",
		"sim.gd": "explored",
		"tech.gd": "done",
		"world.gd": "blocked",
		"zoning.gd": "_district _zone",
	}],
	["only drawn, logged, counted for the bench or listed in a panel", {
		"army.gd": "fx fx_head log_why",
		"citizens.gd": "_gift_logs _gift_open _gift_tick _stats pantry_eaten pantry_in",   # _gift_*: one line of news about the first shelters
		"civ_life.gd": "event_counts player_names player_trades",
		"civs.gd": "work_count",
		"colony.gd": "event_to events fx instant_build",
		"contracts.gd": "_err",
		"creatures.gd": "shield_skipped",
		"government.gd": "last_note",
		"ledger.gd": "_jhead _jn journal now_h",
		"letters.gd": "news",
		"officials.gd": "overrules",
		"orders.gd": "pick_spent probe_spent",
		"planner.gd": "cheap_last cheap_max full_calls full_min_gap warm_calls",
		"sim.gd": "event_to events fx view_rev wx_gen",
		"trade.gd": "ap_log work",
		"transport.gd": "_view_ev last_reason",
		"world.gd": "dirty_chunks gen_count last_gen_usec map_dirty",
	}],
	["scratch space: filled anew each time before it is read", {
		"army.gd": "_cs _cw _fmask _hot _hot_n _mbuf _mg _planes _qbuf _warm n_hot n_warm",
		"choices.gd": "_bj _bjt _bn _bv _cv _pn_all _pn_plan _sn _sv beds eat_half held_meals hid home_bid home_level "
			+ "home_pos lack levy n_members need_2d need_day need_r own_cap own_done own_ids own_kind "
			+ "own_workers prod_day project_gain sell_cap site site_left site_on_hand v want wjob wjt wls "
			+ "workers",
		"civ_life.gd": "_front_pid",   # _frontier_leave sets it just before _frontier reads it, the same day
		"colony_army.gd": "sq",
		"creatures.gd": "_acol _fires _hero_s _hero_t _home_s _home_t _pres _warm_ready",
		"defences.gd": "_buf",
		"entry.gd": "_bsi _build_n _capx _capx_d _chosen _drv _ent _guard _idle _in_units _left _others _pipe _pool "
			+ "_prod_n _rnd _tax _unstaffed _wmx _wtp",
		"exchange.gd": "_pcur _s n_alive n_priv",
		"market.gd": "fl load_goods sel selq",
		"planner.gd": "_gather _ph _pw _rx _ry _tc_g _tc_gen _tc_v _tc_x0 _tc_y0 _used",
		"raids.gd": "cols",
	}],
	["the round of civs in the order of their next day: _build_ring (civ_life.gd) makes it on a load from the saved days, the "
			+ "same round begun at the next one due", {
		"civ_life.gd": "_ri _ring",
	}],
	["player 0's copy of his hero: the live values are sim.hero_* (saved), and _flush_hero (sim.gd) copies them here before "
			+ "another player acts, the army ticks or a save is made", {
		"hero.gd": "air attack_on calm cd cold gait gather guard hp move_dx move_dy pack prev_x prev_y stuck swing "
			+ "work x y",
	}],
	["a mark or a version: a load says 'count again', and the count comes out the same", {
		"army.gd": "_lists_dirty",
		"colony.gd": "_chg _chg_base _wupg_dirty",
		"construction.gd": "_buy _dirty _matb _mcache _prune_at _rb_done _rb_max _rb_ok _rb_pid _rb_py _rb_row _rb_top _si_of "
			+ "_stall_at _touch _work",
		"contracts.gd": "_bl_dirty",
		"deals.gd": "version",
		"diplo.gd": "version",
		"explore.gd": "fog_dirty version",
		"firms.gd": "_dirty",
		"hauling.gd": "dirty version",
		"households.gd": "_ids _ids_dirty",
		"letters.gd": "version",
		"orders.gd": "_open _open_dirty _probes scan_spent version",
		"vehicles.gd": "_veh dirty",
		"world.gd": "chg chg_base edit_ver load_ver pass_ver water_ver",
		"zoning.gd": "_cells _count _dirty",
	}],
	["an empty book or list the host has made already; a load makes it when something first goes in", {
		"civ_life.gd": "_cols",
		"defences.gd": "walls",
		"los.gd": "walls walls_free",
		"orders.gd": "_ex",
		"sim.gd": "deals diplo letters",
		"world.gd": "path_cache",
	}],
	["the second place of a pair: what the screen asked for, kept apart from what the rules ask for", {
		"colony.gd": "_beds2 _beds_gen2 _beds_tick2",
		"host_colony.gd": "_bank2 _bank_tick2 _mk_kind2 _mk_need2 _need2 _room2 _room_tick2 _short2 _short_tick2",
	}],
	["stamped with sim.tick, which has moved on before the first order of a turn asks", {
		"host_colony.gd": "_fr_tick2 _mk_tick _mk_tick2 _need_tick _need_tick2",
	}],
]
