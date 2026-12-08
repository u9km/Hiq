#pragma once

// ══════════════════════════════════════════════════════════════════
// SDK_NYX.hpp — SDK header for NyxAimbot (Mode A)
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

// Game module prerequisites (Tags, AI, MovieScene, UMG, Audio)
#if __has_include("LUCFER-XO_PropertyPath_structs.hpp")
#include "LUCFER-XO_PropertyPath_structs.hpp"
#endif
#if __has_include("LUCFER-XO_TimeManagement_structs.hpp")
#include "LUCFER-XO_TimeManagement_structs.hpp"
#endif
#if __has_include("LUCFER-XO_TimeManagement_classes.hpp")
#include "LUCFER-XO_TimeManagement_classes.hpp"
#endif

#if __has_include("LUCFER-XO_GameplayTags_structs.hpp")
#include "LUCFER-XO_GameplayTags_structs.hpp"
#endif
#if __has_include("LUCFER-XO_GameplayTags_classes.hpp")
#include "LUCFER-XO_GameplayTags_classes.hpp"
#endif

#if __has_include("LUCFER-XO_GameplayTasks_structs.hpp")
#include "LUCFER-XO_GameplayTasks_structs.hpp"
#endif
#if __has_include("LUCFER-XO_GameplayTasks_classes.hpp")
#include "LUCFER-XO_GameplayTasks_classes.hpp"
#endif

#if __has_include("LUCFER-XO_NavigationSystem_structs.hpp")
#include "LUCFER-XO_NavigationSystem_structs.hpp"
#endif
#if __has_include("LUCFER-XO_NavigationSystem_classes.hpp")
#include "LUCFER-XO_NavigationSystem_classes.hpp"
#endif

#if __has_include("LUCFER-XO_AIModule_structs.hpp")
#include "LUCFER-XO_AIModule_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AIModule_classes.hpp")
#include "LUCFER-XO_AIModule_classes.hpp"
#endif

#if __has_include("LUCFER-XO_MovieScene_structs.hpp")
#include "LUCFER-XO_MovieScene_structs.hpp"
#endif
#if __has_include("LUCFER-XO_MovieScene_classes.hpp")
#include "LUCFER-XO_MovieScene_classes.hpp"
#endif

#if __has_include("LUCFER-XO_MovieSceneTracks_structs.hpp")
#include "LUCFER-XO_MovieSceneTracks_structs.hpp"
#endif
#if __has_include("LUCFER-XO_MovieSceneTracks_classes.hpp")
#include "LUCFER-XO_MovieSceneTracks_classes.hpp"
#endif

#if __has_include("LUCFER-XO_UMG_structs.hpp")
#include "LUCFER-XO_UMG_structs.hpp"
#endif
#if __has_include("LUCFER-XO_UMG_classes.hpp")
#include "LUCFER-XO_UMG_classes.hpp"
#endif

#if __has_include("LUCFER-XO_AnimGraphRuntime_structs.hpp")
#include "LUCFER-XO_AnimGraphRuntime_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AnimGraphRuntime_classes.hpp")
#include "LUCFER-XO_AnimGraphRuntime_classes.hpp"
#endif

#if __has_include("LUCFER-XO_AudioMixer_structs.hpp")
#include "LUCFER-XO_AudioMixer_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AudioMixer_classes.hpp")
#include "LUCFER-XO_AudioMixer_classes.hpp"
#endif

#if __has_include("LUCFER-XO_AkAudio_structs.hpp")
#include "LUCFER-XO_AkAudio_structs.hpp"
#endif
#if __has_include("LUCFER-XO_AkAudio_classes.hpp")
#include "LUCFER-XO_AkAudio_classes.hpp"
#endif

// Game-specific (ABRPlayerCharacterBase, AASTExtraPlayerCharacter,
//                AASTExtraPlayerState, ASTExtraGameStateBase, etc.)
#include "LUCFER-XO_ShadowTrackerExtra_structs.hpp"
#include "LUCFER-XO_ShadowTrackerExtra_classes.hpp"
