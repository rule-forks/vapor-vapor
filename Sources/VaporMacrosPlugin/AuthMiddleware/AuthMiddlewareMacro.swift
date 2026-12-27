#if MacroRouting
    public import SwiftSyntax
    public import SwiftSyntaxMacros

    public struct AuthMiddlewareMacro: PeerMacro, DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try GroupingMacroHelpers.validateGroupContext(in: context)
            return []
        }

        public static func expansion(
            of node: AttributeSyntax,
            providingPeersOf declaration: some DeclSyntaxProtocol,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            []
        }
    }
#endif
