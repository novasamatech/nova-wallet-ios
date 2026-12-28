@attached(peer, names: suffixed(Call), suffixed(Observer), suffixed(Forwarding), suffixed(Seam))
@attached(extension, names: arbitrary)
public macro ModuleSeam() = #externalMacro(module: "NovaModuleSeamMacros", type: "ModuleSeamMacro")

@attached(peer, names: suffixed(Call), suffixed(Observer), suffixed(Forwarding), suffixed(Seam))
@attached(extension, names: arbitrary)
public macro ModuleSeam(refining: Any.Type...) = #externalMacro(
    module: "NovaModuleSeamMacros",
    type: "ModuleSeamMacro"
)

public enum ModuleSeamPhase {
    case will
    case did
}
