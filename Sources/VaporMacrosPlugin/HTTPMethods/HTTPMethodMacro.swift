#if MacroRouting
    import HTTPTypes
    public import SwiftSyntax
    public import SwiftSyntaxMacros

    public struct HTTPMethodMacro: PeerMacro {
        public static func expansion(
            of node: AttributeSyntax,
            providingPeersOf declaration: some DeclSyntaxProtocol,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            guard let arguments = node.arguments?.as(LabeledExprListSyntax.self) else {
                throw MacroError.missingArguments("Method")
            }

            let methodArg = arguments.first { arg in
                arg.label?.text != "on"
            }
            guard let methodArg else {
                throw MacroError.missingArguments("Method")
            }

            let methodExpr = methodArg.expression

            guard let memberAccess = methodExpr.as(MemberAccessExprSyntax.self) else {
                throw MacroError.invalidHTTPMethod(methodExpr.description)
            }
            let methodName = memberAccess.declName.baseName.text
            guard let httpMethod = HTTPRequest.Method(methodName) else {
                throw MacroError.invalidHTTPMethod(methodName)
            }

            return try HTTPMethodMacroUtilities.expansion(
                of: node,
                providingPeersOf: declaration,
                in: context,
                for: httpMethod,
                customHTTPMethod: true
            )
        }
    }
#endif
