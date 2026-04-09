# Next Architecture - Character Pooling & Scene Generation Issues

**Date:** 2026-04-05
**Status:** Investigation & Planning
**Priority:** High (Budget & Performance Impact)

---

## Problem 1: Scene Generation Not Producing Full VN Content

### Current Behavior
When clicking "Generate Scenes" button, the system only stores scene **metadata** in Firestore, not the full interactive VN dialogue/branching content.

**Evidence:**
- `assets/temp/scene_gen_generated.md` - Shows only metadata (character, concept_target, misconception_target)
- `assets/temp/scene_gen_ideal.md` - Shows what SHOULD be generated (full dialogue tree with [narration], [character:Name], [player_prompt] tags)

**Expected Behavior:**
Full VN scene with:
- Opening narration
- Character dialogue with emotion tags
- Multi-choice player prompts (A/B/C/D options)
- Branching responses per choice
- Freeform high-mark questions (🔑 marker)
- Strong/weak response branches
- Journal update narration

### Root Cause
The scene generation IS implemented correctly in the code:

**Files Involved:**
- `app/backend/features/arc/service.py:488-553` - `generate_scene_content()` function
- `app/prompts/system/scene_generation.md` - System prompt (CORRECT)
- `app/prompts/examples/bridge_scene_example.md` - Example template
- `app/prompts/examples/deep_scene_example.md` - Example template

**What's Working:**
1. Prompts are loaded correctly (line 514-516)
2. Gemini is called with proper context (line 541-546)
3. Content should be saved to `generated_scene_content` field (line 549-551)

**What Needs Investigation:**
1. ✅ Backend endpoint exists: `POST /api/arc/{arc_id}/generate-scenes` (implemented)
2. ✅ Frontend calls it correctly (implemented)
3. ❓ **CHECK:** Is Gemini actually returning full content or just metadata?
4. ❓ **CHECK:** Is the content being saved to the correct Firestore field?
5. ❓ **CHECK:** Are we reading `generated_scene_content` field when displaying scenes?

**Testing Plan:**
1. Click "Generate Scenes" button in teacher dashboard
2. Check backend logs for Gemini API calls
3. Query Firestore `scenes` collection directly to verify `generated_scene_content` field exists and has full content
4. If field is empty → Gemini API issue
5. If field has content → Frontend not reading correct field

**Files to Check:**
- `app/backend/features/arc/routes.py:166-206` - Scene generation endpoint
- Backend logs (check Gemini response length)
- Firestore console → `scenes` collection → check `generated_scene_content` field

---

## Problem 2: Inefficient Character Storage (Redundancy)

### Current Implementation
Characters are stored in **TWO** locations:

**Location 1: arcs collection**
```
arcs/{arc_id}
  └─ narrative_arc
      └─ scenes[]
          └─ character { name, role, personality_prompt, archetype, ... }
```

**Location 2: scenes collection**
```
scenes/{scene_id}
  └─ character { name, role, personality_prompt, archetype, ... }
```

**Evidence:**
- `app/backend/features/arc/service.py:468-483` - Writes characters to scenes collection
- `app/backend/features/arc/service.py:420-446` - Adds characters to narrative_arc
- `app/backend/features/arc/routes.py:89-115` - Reads from scenes collection
- `teacher-dashboard/app/components/features/arc-generator/ArcReview.tsx` - Displays from arc.scenes

### Proposed Solution
**Single Source of Truth:** Store characters ONLY in `scenes` collection.

**Changes Required:**
1. Remove character data from `narrative_arc.scenes[]` in arcs collection
2. Update `app/backend/features/arc/service.py:420-446` to NOT include character in narrative_arc
3. Keep character generation and storage in scenes collection (lines 468-483) ✅
4. Frontend already reads from scenes collection ✅

**Benefits:**
- Reduced storage (no duplication)
- Consistent data (one source of truth)
- Easier updates (change in one place)

---

## Problem 3: Per-Student Character Generation (Budget Inefficiency)

### Current Implementation
**Character generation happens PER STUDENT:**

**Evidence:**
- `app/backend/features/arc/service.py:406-414` - `generate_character()` called per scene
- `app/backend/features/arc/character_generator.py` - Gemini API call per character
- Input: `student_subjects`, `student_extracurriculars`, `concept_target`

**Current Cost Model:**
- 10 students × 4 scenes = **40 character generation API calls**
- Each call uses Gemini with character generation prompt

### Proposed Solution: Character Pooling

**Architecture:**
```
Arc Creation:
  └─ For each scene (1-4 scenes):
      └─ Generate 2 character variants
      └─ Store in character_pools collection

Student Assignment:
  └─ For each student:
      └─ For each scene:
          └─ Randomly assign variant A or B from pool
          └─ Store assignment in student_scene_assignments
```

**New Collections:**

**character_pools collection:**
```javascript
{
  pool_id: "pool_scene1_class_ECON101",
  arc_id: "abc-123",
  scene_order: 1,
  variants: [
    {
      variant_id: "A",
      character: { name: "Kenji", role: "Barista", ... }
    },
    {
      variant_id: "B",
      character: { name: "Maya", role: "Shop Owner", ... }
    }
  ]
}
```

**student_scene_assignments collection:**
```javascript
{
  student_id: "student_10234567",
  arc_id: "abc-123",
  scene_order: 1,
  assigned_variant: "A",
  character_pool_id: "pool_scene1_class_ECON101",
  status: "not_started" | "started" | "completed",
  started_at: timestamp | null,
  completed_at: timestamp | null
}
```

**Cost Reduction:**
- Old: 10 students × 4 scenes = **40 API calls**
- New: 2 variants × 4 scenes = **8 API calls**
- **Savings: 80% reduction in character generation costs**

**Implementation Files to Create/Modify:**

**New Service:**
- `app/backend/features/character_pools/service.py` - Pool generation logic
- `app/backend/features/character_pools/routes.py` - Pool management endpoints
- `app/backend/features/character_pools/schemas.py` - Pydantic models

**Modify Existing:**
- `app/backend/features/arc/service.py:397-419` - Replace per-student generation with pool generation
- `app/backend/features/arc/service.py:468-483` - Store pool reference instead of character data

**Algorithm:**
```python
async def generate_character_pools_for_arc(arc_id, scenes, db):
    """Generate 2 character variants per scene"""
    for scene in scenes:
        pool_id = f"pool_scene{scene.scene_order}_arc_{arc_id}"
        variants = []

        # Generate 2 variants
        for variant_label in ["A", "B"]:
            # Use GENERIC student profile (no personalization)
            character = await generate_character(
                student_subjects=[curriculum_data.subject],  # Generic
                student_extracurriculars=[],  # Generic
                concept_target=scene.concept_target,
                scene_type=scene.scene_type,
                scene_order=scene.scene_order,
                preferred_archetype=scene.archetype,
                used_names=used_names
            )

            variants.append({
                "variant_id": variant_label,
                "character": character.model_dump()
            })

        # Store pool
        await db.collection("character_pools").document(pool_id).set({
            "pool_id": pool_id,
            "arc_id": arc_id,
            "scene_order": scene.scene_order,
            "variants": variants
        })

async def assign_characters_to_student(student_id, arc_id, db):
    """Randomly assign variants when student accesses arc"""
    pools = await db.collection("character_pools").where("arc_id", "==", arc_id).stream()

    async for pool_doc in pools:
        pool = pool_doc.to_dict()
        # Random selection
        assigned_variant = random.choice(["A", "B"])

        await db.collection("student_scene_assignments").document(
            f"{student_id}_{arc_id}_scene{pool['scene_order']}"
        ).set({
            "student_id": student_id,
            "arc_id": arc_id,
            "scene_order": pool["scene_order"],
            "assigned_variant": assigned_variant,
            "character_pool_id": pool["pool_id"],
            "status": "not_started",
            "started_at": None,
            "completed_at": None
        })
```

---

## Problem 4: Student Scene Status Tracking

### Current Implementation
**Missing:** No tracking of which students have started/completed scenes.

### Requirements

**Status States:**
1. **blank** (styled) - Arc published but student hasn't accessed yet
2. **started** - Student clicked the scene link
3. **completed** - Student finished the scene and submitted responses

**Trigger Points:**
1. Arc published → All enrolled students get assignments with status `null` (display as blank/styled)
2. Student clicks scene link → Update `status: "started"`, set `started_at` timestamp
3. Student completes scene → Update `status: "completed"`, set `completed_at` timestamp

**Implementation:**

**Backend Endpoint:**
```python
# app/backend/features/scenes/routes.py

@router.post("/student/{student_id}/arc/{arc_id}/scene/{scene_order}/start")
async def start_scene(
    student_id: str,
    arc_id: str,
    scene_order: int,
    user: Annotated[dict, Depends(get_current_user)],
    db=Depends(get_firestore_db),
):
    """Mark scene as started when student clicks it"""
    assignment_id = f"{student_id}_{arc_id}_scene{scene_order}"

    await db.collection("student_scene_assignments").document(assignment_id).update({
        "status": "started",
        "started_at": firestore.SERVER_TIMESTAMP
    })

    return {"status": "started"}
```

**Frontend (Student Dashboard):**
```typescript
// student-dashboard/app/scenes/[sceneId]/page.tsx

useEffect(() => {
  const markSceneStarted = async () => {
    await api.scenes.start(studentId, arcId, sceneOrder);
  };
  markSceneStarted();
}, []);
```

**Teacher Dashboard Display:**
```typescript
// Show student progress in class dashboard
{students.map(student => {
  const assignment = getAssignment(student.id, arc.id, scene.order);
  const statusStyle =
    !assignment || !assignment.status ? 'text-tertiary/40' :  // blank styled
    assignment.status === 'started' ? 'text-wheat' :           // started
    assignment.status === 'completed' ? 'text-mastery' :       // completed
    'text-tertiary/40';

  return <div className={statusStyle}>...</div>
})}
```

---

## Implementation Checklist

### Phase 1: Investigation & Bug Fixes
- [ ] Test scene generation and verify Gemini returns full VN content
- [ ] Check Firestore `scenes.generated_scene_content` field
- [ ] Verify backend logs show full content being saved
- [ ] Fix frontend if not reading `generated_scene_content` correctly
- [ ] Remove character data from `narrative_arc` (storage cleanup)

### Phase 2: Character Pooling System
- [ ] Create `character_pools` collection schema
- [ ] Create `student_scene_assignments` collection schema
- [ ] Implement `generate_character_pools_for_arc()` in arc service
- [ ] Implement `assign_characters_to_student()` helper function
- [ ] Modify arc generation to use pooling instead of per-student
- [ ] Add backend endpoints for pool management
- [ ] Test with 2 students, verify different variants assigned

### Phase 3: Student Status Tracking
- [ ] Create `student_scene_assignments` tracking (if not done in Phase 2)
- [ ] Add `POST /api/scenes/student/{student_id}/arc/{arc_id}/scene/{scene_order}/start` endpoint
- [ ] Add `POST /api/scenes/student/{student_id}/arc/{arc_id}/scene/{scene_order}/complete` endpoint
- [ ] Update student dashboard to call `start` on scene load
- [ ] Update student dashboard to call `complete` on scene submission
- [ ] Update teacher dashboard to display status indicators
- [ ] Style blank/started/completed states correctly

### Phase 4: Testing & Validation
- [ ] Generate arc for test class
- [ ] Generate scenes and verify full VN content
- [ ] Verify only 8 character generation calls (2 × 4 scenes)
- [ ] Assign to 2 students, verify random variant distribution
- [ ] Have students access scenes, verify status changes
- [ ] Check teacher dashboard shows correct status for each student
- [ ] Verify budget reduction vs old system

---

## Files Reference

### Backend Core Files
- `app/backend/features/arc/service.py` - Arc & scene generation orchestration
- `app/backend/features/arc/routes.py` - Arc API endpoints
- `app/backend/features/arc/schemas.py` - Pydantic models
- `app/backend/features/arc/character_generator.py` - Character creation

### Prompt Files
- `app/prompts/system/scene_generation.md` - Scene generation system prompt
- `app/prompts/examples/bridge_scene_example.md` - Bridge scene template
- `app/prompts/examples/deep_scene_example.md` - Deep scene template

### Frontend Files
- `teacher-dashboard/app/class/[classId]/page.tsx` - Class dashboard with arc status
- `teacher-dashboard/app/arc/[arcId]/page.tsx` - Arc details with scene management
- `teacher-dashboard/app/components/features/arc-generator/ArcReview.tsx` - Arc review component
- `teacher-dashboard/app/lib/api.ts` - API client

### New Files to Create
- `app/backend/features/character_pools/service.py` (NEW)
- `app/backend/features/character_pools/routes.py` (NEW)
- `app/backend/features/character_pools/schemas.py` (NEW)
- `app/backend/features/scenes/routes.py` (NEW) - Student scene tracking
- `student-dashboard/app/scenes/[sceneId]/page.tsx` (ENHANCE) - Add status tracking

---

## Success Metrics

**Scene Generation:**
- ✅ Generate 1 arc → scenes table has `generated_scene_content` field populated
- ✅ Content includes full dialogue tree with branching
- ✅ Content matches `scene_gen_ideal.md` structure

**Character Pooling:**
- ✅ 10 students × 4 scenes = only **8** character generation API calls
- ✅ Each student gets random variant (verify distribution ~50/50)
- ✅ Storage reduced by removing character duplication from arcs

**Status Tracking:**
- ✅ Published arc → all students show blank (styled)
- ✅ Student clicks scene → status changes to "started"
- ✅ Student completes → status changes to "completed"
- ✅ Teacher sees real-time status updates

---

## Notes

**Budget Impact:**
- Current system: 40 character generations per class (10 students × 4 scenes)
- New system: 8 character generations per class (2 variants × 4 scenes)
- **80% cost reduction on character generation**

**Variety Maintained:**
- Students still get unique experiences (random variant assignment)
- 2 variants provides sufficient variety without personalization overhead
- Characters remain pedagogically sound (same concept_target, archetype)

**Backward Compatibility:**
- Existing arcs can continue to work with old system
- New arcs use pooling system
- Migration script can convert old arcs to pooling if needed
