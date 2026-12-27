#if MacroRouting
    import Algorithms
    import HTTPTypes
    public import SwiftSyntax
    import SwiftSyntaxBuilder
    public import SwiftSyntaxMacros

    #if canImport(FoundationEssentials)
        import FoundationEssentials
    #else
        import Foundation
    #endif

    enum FreestandingRouteMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext,
            for method: HTTPRequest.Method,
            customHTTPMethod: Bool = false
        ) throws -> [DeclSyntax] {
            let arguments = node.arguments

            var routeRegistrationVariable: String? = nil
            var pathArguments: [LabeledExprSyntax] = []
            var skippedHTTPMethod = false

            for argument in arguments {
                if argument.label?.text == "on" {
                    routeRegistrationVariable = String(argument.expression.description.trimming(while: \.isWhitespace))
                    continue
                }
                if customHTTPMethod && !skippedHTTPMethod {
                    skippedHTTPMethod = true
                    continue
                }
                pathArguments.append(argument)
            }

            guard let routeRegistrationVariable else {
                throw MacroError.missingArguments("Route")
            }

            guard let trailingClosure = node.trailingClosure else {
                throw MacroError.missingArguments("Route")
            }

            var parameterTypes: [String] = []
            var currentDynamicPathParameterIndex = 0
            var pathComponents: [String] = []

            for arg in pathArguments {
                let exprStr = arg.expression.description.trimming(while: \.isWhitespace)

                if exprStr.hasSuffix(".self") {
                    let typeName = exprStr.replacing(".self", with: "")
                    parameterTypes.append(String(typeName))
                    pathComponents.append(":\(typeName.lowercased())\(currentDynamicPathParameterIndex)")
                    currentDynamicPathParameterIndex += 1
                } else {
                    let cleaned = exprStr.trimming(while: { $0 == "\"" })
                    pathComponents.append(String(cleaned))
                }
            }

            let path = pathComponents.joined(separator: "\", \"")
            let pathRegistration =
                if path == "" {
                    ""
                } else {
                    ", \"\(path)\""
                }

            var closureParams: [(label: String, name: String)] = []
            if let signature = trailingClosure.signature {
                if case .parameterClause(let parameterClause) = signature.parameterClause {
                    for (index, param) in parameterClause.parameters.enumerated() {
                        if index == 0 { continue }
                        let name = param.secondName?.text ?? param.firstName.text
                        closureParams.append((label: name, name: name))
                    }
                }
            }

            var parameterExtraction = ""
            var callParameters = ""

            for (index, paramType) in parameterTypes.enumerated() {
                let parameterName = "\(paramType.lowercased())\(index)"
                parameterExtraction += """
                    let \(parameterName) = try req.parameters.require("\(parameterName)", as: \(paramType).self)

                    """
                callParameters += ", \(parameterName)"
            }

            let isAsync = trailingClosure.signature?.effectSpecifiers?.asyncSpecifier != nil

            let registration: DeclSyntax

            if parameterTypes.isEmpty {
                registration = """
                    let _ = \(raw: routeRegistrationVariable).on(.\(raw: String(describing: method).lowercased())\(raw: pathRegistration)) { req -> Response in
                        let _closure = \(trailingClosure)
                        let result: some ResponseEncodable = try \(raw: isAsync ? "await " : "")_closure(req)
                        return try await result.encodeResponse(for: req)
                    }
                    """
            } else {
                registration = """
                    let _ = \(raw: routeRegistrationVariable).on(.\(raw: String(describing: method).lowercased())\(raw: pathRegistration)) { req -> Response in
                        \(raw: parameterExtraction)let _closure = \(trailingClosure)
                        let result: some ResponseEncodable = try \(raw: isAsync ? "await " : "")_closure(req\(raw: callParameters))
                        return try await result.encodeResponse(for: req)
                    }
                    """
            }

            return [registration]
        }
    }

    public struct FreestandingGetMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try FreestandingRouteMacro.expansion(of: node, in: context, for: .get)
        }
    }

    public struct FreestandingPostMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try FreestandingRouteMacro.expansion(of: node, in: context, for: .post)
        }
    }

    public struct FreestandingPutMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try FreestandingRouteMacro.expansion(of: node, in: context, for: .put)
        }
    }

    public struct FreestandingDeleteMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try FreestandingRouteMacro.expansion(of: node, in: context, for: .delete)
        }
    }

    public struct FreestandingPatchMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try FreestandingRouteMacro.expansion(of: node, in: context, for: .patch)
        }
    }

    public struct FreestandingHTTPMethodMacro: DeclarationMacro {
        public static func expansion(
            of node: some FreestandingMacroExpansionSyntax,
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            let arguments = node.arguments
            guard let firstArg = arguments.first else {
                throw MacroError.missingArguments("Route")
            }

            let methodText = firstArg.expression.description.trimming(while: \.isWhitespace)
            guard let memberAccess = firstArg.expression.as(MemberAccessExprSyntax.self) else {
                throw MacroError.invalidHTTPMethod(String(methodText))
            }
            let baseName = memberAccess.declName.baseName.text
            let methodName = baseName.prefix(1).uppercased() + baseName.dropFirst()
            guard let method = HTTPRequest.Method(rawValue: methodName) else {
                throw MacroError.invalidHTTPMethod(String(methodText))
            }

            return try FreestandingRouteMacro.expansion(of: node, in: context, for: method, customHTTPMethod: true)
        }
    }
#endif
