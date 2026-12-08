#pragma once

// ══════════════════════════════════════════════════════════════════
// SDK_NYX.hpp — minimal SDK header for NyxAimbot (Mode A)
// Only includes what we need; 8 files instead of 500.
// ══════════════════════════════════════════════════════════════════

#include <set>
#include <string>
#include <cstdint>
#include <vector>

// Core system (UObject, TArray, FName, TUObjectArray, FNamePool)
#include "LUCFER-XO_Basic.hpp"

// Object system (UClass, UFunction, UStruct, UProperty)
#include "LUCFER-XO_CoreUObject_structs.hpp"
#include "LUCFER-XO_CoreUObject_classes.hpp"

// Engine (AActor, APawn, ACharacter, AController, APlayerController,
//         UWorld, ULevel, USceneComponent, USkeletalMeshComponent,
//         UPrimitiveComponent)
#include "LUCFER-XO_Engine_structs.hpp"
#include "LUCFER-XO_Engine_classes.hpp"

// Game-specific (ABRPlayerCharacterBase, AASTExtraPlayerCharacter,
//               AASTExtraPlayerState, ASTExtraGameStateBase, etc.)
#include "LUCFER-XO_ShadowTrackerExtra_structs.hpp"
#include "LUCFER-XO_ShadowTrackerExtra_classes.hpp"
