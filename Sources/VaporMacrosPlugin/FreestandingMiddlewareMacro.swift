#if MacroRouting
    public import SwiftSyntax
    public import SwiftSyntaxMacros

    public struct FreestandingMiddlewareMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try GroupingMacroHelpers.validateGroupContext(in: context)
            return []
        }
    }
#endif
