#pragma once

// ══════════════════════════════════════════════════════════════════
// SDK_NYX.hpp — minimal clean SDK header for sdk_impl.c
// Only includes Basic + CoreUObject + Engine (and its prerequisites)
// ══════════════════════════════════════════════════════════════════

#include <cstdint>
#include <set>
#include <string>
#include <vector>

// Core system (UObject, TArray, FName, TUObjectArray, FNamePool)
#include "LUCFER-XO_Basic.hpp"

// Object system (UClass, UFunction, UStruct, UProperty)
#include "LUCFER-XO_CoreUObject_structs.hpp"
#include "LUCFER-XO_CoreUObject_classes.hpp"

// Engine prerequisites
#if __has_include("LUCFER-XO_CoreOnline_structs.hpp")
#include "LUCFER-XO_CoreOnline_structs.hpp"
#endif
#if __has_include("LUCFER-XO_DeveloperSettings_structs.hpp")
#include "LUCFER-XO_DeveloperSettings_structs.hpp"
#endif
#if __has_include("LUCFER-XO_DeveloperSettings_classes.hpp")
#include "LUCFER-XO_DeveloperSettings_classes.hpp"
#endif
#if __has_include("LUCFER-XO_InputCore_structs.hpp")
#include "LUCFER-XO_InputCore_structs.hpp"
#endif
#if __has_include("LUCFER-XO_InputCore_classes.hpp")
#include "LUCFER-XO_InputCore_classes.hpp"
#endif
#if __has_include("LUCFER-XO_SlateCore_structs.hpp")
#include "LUCFER-XO_SlateCore_structs.hpp"
#endif
#if __has_include("LUCFER-XO_SlateCore_classes.hpp")
#include "LUCFER-XO_SlateCore_classes.hpp"
#endif
#if __has_include("LUCFER-XO_Slate_structs.hpp")
#include "LUCFER-XO_Slate_structs.hpp"
#endif
#if __has_include("LUCFER-XO_Slate_classes.hpp")
#include "LUCFER-XO_Slate_classes.hpp"
#endif
#if __has_include("LUCFER-XO_PhysicsCore_structs.hpp")
#include "LUCFER-XO_PhysicsCore_structs.hpp"
#endif
#if __has_include("LUCFER-XO_PhysicsCore_classes.hpp")
#include "LUCFER-XO_PhysicsCore_classes.hpp"
#endif
#if __has_include("LUCFER-XO_PacketHandler_structs.hpp")
#include "LUCFER-XO_PacketHandler_structs.hpp"
#endif
#if __has_include("LUCFER-XO_PacketHandler_classes.hpp")
#include "LUCFER-XO_PacketHandler_classes.hpp"
#endif
#if __has_include("LUCFER-XO_AnimationCore_structs.hpp")
#include "LUCFER-XO_AnimationCore_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AnimationCore_classes.hpp")
#include "LUCFER-XO_AnimationCore_classes.hpp"
#endif
#if __has_include("LUCFER-XO_ClothingSystemRuntimeInterface_structs.hpp")
#include "LUCFER-XO_ClothingSystemRuntimeInterface_structs.hpp"
#endif
#if __has_include("LUCFER-XO_ClothingSystemRuntimeInterface_classes.hpp")
#include "LUCFER-XO_ClothingSystemRuntimeInterface_classes.hpp"
#endif
#if __has_include("LUCFER-XO_ClothingSystemRuntime_structs.hpp")
#include "LUCFER-XO_ClothingSystemRuntime_structs.hpp"
#endif
#if __has_include("LUCFER-XO_ClothingSystemRuntimeCommon_structs.hpp")
#include "LUCFER-XO_ClothingSystemRuntimeCommon_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AudioPlatformConfiguration_structs.hpp")
#include "LUCFER-XO_AudioPlatformConfiguration_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AudioExtensions_structs.hpp")
#include "LUCFER-XO_AudioExtensions_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AudioExtensions_classes.hpp")
#include "LUCFER-XO_AudioExtensions_classes.hpp"
#endif
#if __has_include("LUCFER-XO_MeshDescription_structs.hpp")
#include "LUCFER-XO_MeshDescription_structs.hpp"
#endif
#if __has_include("LUCFER-XO_MeshDescription_classes.hpp")
#include "LUCFER-XO_MeshDescription_classes.hpp"
#endif
#if __has_include("LUCFER-XO_StaticMeshDescription_structs.hpp")
#include "LUCFER-XO_StaticMeshDescription_structs.hpp"
#endif
#if __has_include("LUCFER-XO_StaticMeshDescription_classes.hpp")
#include "LUCFER-XO_StaticMeshDescription_classes.hpp"
#endif

// Engine (AActor, APawn, ACharacter, AController, APlayerController,
//         UWorld, ULevel, USceneComponent, USkeletalMeshComponent)
#include "LUCFER-XO_Engine_structs.hpp"
#include "LUCFER-XO_Engine_classes.hpp"
