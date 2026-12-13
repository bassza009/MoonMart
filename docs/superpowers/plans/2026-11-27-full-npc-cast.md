# Full prepared NPC cast integration

Prepared assets: 12 humans, 9 regular/special ghosts and the separate Shift Haunter (22 characters, 198 meshes). Existing imported asset 111837309248206, v2 for the original cast and v3 for monk/manager/relic seeker, was already installed. No duplicate upload was needed.

Runtime locations: 21 models in ServerStorage.AssetTemplates.Npcs; skinned Haunter in ReplicatedStorage.Shared.ShiftHaunterMesh. The Haunter has five meshes and 29 bones. Existing imported textures, rigs and hair overrides are preserved.

Nine previously unassigned models now have gameplay paths:

- Evening clerk: existing tutorial handover, cleared on completion/reset.
- Inspector: existing customer browsing/checkout pool.
- Patrol officer: same visitor route during 02:00–04:59.
- Delivery driver: replaces the block placeholder for real 03:00 deliveries.
- Backdoor knocker: false deliveries; removed on breach/expiration/reset.
- Unblinking stare: existing blue-light event.
- Lens phantom: existing CCTV event, visible only in CCTV.
- Anomalous corpse / former manager: variants of the existing special-ghost incursion.

Event actors are visual bindings; this change adds no new strike or death rules. The shop-window event continues using the Shift Haunter. Existing 3-strike bite sequence is preserved.

Verification: tests/studio/NpcCast.spec.luau passed 22/22 in Studio Play/server. All 21 templates spawn through the real NpcDirectorService, preserve CastSource/textured meshes, bind five movement motors, move toward a waypoint and animate the hip. Haunter binds 29 bones and animates jaw/hair between seated and jump poses. Event actor replacement/end cleanup and real-to-false delivery replacement/breach cleanup passed. Viewed all 21 regular templates in a temporary preview; removed preview and restored original night lighting afterward. Studio server/client boot completed without errors. Saved to Roblox TeamCreate version 259 (not published).

Backup: ServerStorage.NpcCastIntegrationBackup_20261127 contains the five modified original scripts. Source additions: NpcCastModels and EventCast. Dynamic CCTV visibility is applied to parts arriving after client startup.

ALL CAFE: cream/brown finish and readable title verified visually; local replay script recovered from the applied Studio properties after its previous file contained null bytes.
