#if MacroRouting
    import Algorithms
    import HTTPTypes
    import SwiftSyntax
    import SwiftSyntaxBuilder
    import SwiftSyntaxMacros

    #if canImport(FoundationEssentials)
        import FoundationEssentials
    #else
        import Foundation
    #endif

    enum HTTPMethodMacroUtilities {
    }

    extension HTTPMethodMacroUtilities {
        public static func expansion(
            of node: AttributeSyntax,
            providingPeersOf declaration: some DeclSyntaxProtocol,
            in context: some MacroExpansionContext,
            for method: HTTPRequest.Method,
            customHTTPMethod: Bool = false,
            decodesContentArgument: Bool = false
        ) throws -> [DeclSyntax] {
            let macroName = node.attributeName.trimmedDescription

            guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
                throw MacroError.notAFunction(macroName)
            }

            if isInsideGroupingMacro(context: context) {
                return []
            }

            let arguments: LabeledExprListSyntax? =
                switch node.arguments {
                case .argumentList(let arguments): arguments
                default: nil
                }

            let bodyType: String? =
                if decodesContentArgument,
                    let contentArgument = arguments?.first(where: { $0.label?.text == "content" }),
                    contentArgument.expression.trimmedDescription.hasSuffix(".self")
                {
                    String(contentArgument.expression.trimmedDescription.dropLast(".self".count))
                } else {
                    nil
                }

            var funcParameters: [FunctionParameterSyntax] = []

            guard !funcDecl.signature.parameterClause.parameters.isEmpty else {
                throw MacroError.missingRequest
            }

            for (index, parameter) in funcDecl.signature.parameterClause.parameters.enumerated() {
                if index == 0 {
                    guard parameter.type.description == "Request" else {
                        throw MacroError.missingRequest
                    }
                } else {
                    funcParameters.append(parameter)
                }
            }

            let authInfo = parseAuthMiddleware(from: funcDecl)

            var pathParams: [FunctionParameterSyntax] = []
            var allParamsWithAuth: [(param: FunctionParameterSyntax, isAuth: Bool, isOptionalAuth: Bool)] = []
            var foundBodyParameter = false

            for param in funcParameters {
                if !foundBodyParameter, let bodyType, param.type.trimmedDescription == bodyType {
                    allParamsWithAuth.append((param: param, isAuth: false, isOptionalAuth: false))
                    pathParams.append(param)
                    foundBodyParameter = true
                    continue
                }
                if let authInfo {
                    let paramType = param.type.trimmedDescription
                    let strippedType =
                        paramType.hasSuffix("?")
                        ? String(paramType.dropLast())
                        : paramType.hasPrefix("Optional<") && paramType.hasSuffix(">")
                            ? String(paramType.dropFirst("Optional<".count).dropLast())
                            : paramType
                    if strippedType == authInfo.type {
                        let isOptional = paramType != strippedType
                        allParamsWithAuth.append((param: param, isAuth: true, isOptionalAuth: isOptional))
                    } else {
                        allParamsWithAuth.append((param: param, isAuth: false, isOptionalAuth: false))
                        pathParams.append(param)
                    }
                } else {
                    allParamsWithAuth.append((param: param, isAuth: false, isOptionalAuth: false))
                    pathParams.append(param)
                }
            }

            if let authInfo {
                guard allParamsWithAuth.contains(where: { $0.isAuth }) else {
                    throw MacroError.authParameterNotFound(authInfo.type)
                }
            }

            if let bodyType {
                guard let bodyParameter = pathParams.first,
                    bodyParameter.type.trimmedDescription == bodyType
                else {
                    throw MacroError.bodyParameterNotFound(bodyType)
                }
                pathParams.removeFirst()

                guard let returnType = funcDecl.signature.returnClause?.type.trimmedDescription,
                    returnType != "Void", returnType != "()"
                else {
                    throw MacroError.invalidResponseReturnType(macroName)
                }
            }

            var parameterTypes: [String] = []
            var routeRegistrationVariable: String? = nil

            var skippedHTTPMethod = false
            if let arguments {
                for (_, argument) in arguments.enumerated() {
                    if argument.label?.text == "on" {
                        routeRegistrationVariable = String(argument.expression.description.trimming(while: \.isWhitespace))
                        continue
                    }
                    if argument.label?.text == "content" {
                        continue
                    }
                    if customHTTPMethod && !skippedHTTPMethod {
                        skippedHTTPMethod = true
                        continue
                    }
                    let exprStr = argument.expression.description.trimming(while: \.isWhitespace)

                    if exprStr.hasSuffix(".self") {
                        let typeName = exprStr.replacing(".self", with: "")
                        parameterTypes.append(String(typeName))
                    }
                }
            }

            guard pathParams.count == parameterTypes.count else {
                throw MacroError.invalidNumberOfParameters(macroName, parameterTypes.count, pathParams.count)
            }

            let functionName = funcDecl.name.text

            var parameterExtraction = ""
            var callParameters = "req: req"
            var pathParamIndex = 0
            var needsBodyParameter = bodyType != nil

            for (param, isAuth, isOptionalAuth) in allParamsWithAuth {
                let functionParameterName = param.firstName.text
                if isAuth, let authInfo {
                    let varName = param.secondName?.text ?? param.firstName.text
                    if isOptionalAuth {
                        parameterExtraction += """
                            let \(varName) = req.auth.get(\(authInfo.type).self)

                            """
                    } else {
                        parameterExtraction += """
                            let \(varName) = try req.auth.require(\(authInfo.type).self)

                            """
                    }
                    callParameters += ", \(functionParameterName): \(varName)"
                } else if needsBodyParameter, let bodyType {
                    parameterExtraction += """
                        let body = try await req.content.decode(\(bodyType).self)

                        """
                    callParameters += ", \(functionParameterName): body"
                    needsBodyParameter = false
                } else {
                    let paramType = parameterTypes[pathParamIndex]
                    let parameterName = "\(paramType.lowercased())\(pathParamIndex)"
                    parameterExtraction += """
                        let \(parameterName) = try req.parameters.require("\(paramType.lowercased())\(pathParamIndex)", as: \(paramType).self)

                        """
                    callParameters += ", \(functionParameterName): \(parameterName)"
                    pathParamIndex += 1
                }
            }

            let isAsyncFunction = funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil

            if routeRegistrationVariable == nil {
                for lexicalSyntax in context.lexicalContext {
                    guard let enclosingFunc = lexicalSyntax.as(FunctionDeclSyntax.self) else {
                        continue
                    }
                    for param in enclosingFunc.signature.parameterClause.parameters {
                        let typeName = param.type.trimmedDescription
                        if typeName.contains("Application") || typeName.contains("RoutesBuilder") {
                            routeRegistrationVariable = param.secondName?.text ?? param.firstName.text
                            break
                        }
                    }
                    if routeRegistrationVariable != nil { break }
                }
            }

            let isInsideType = context.lexicalContext.contains { lexical in
                lexical.is(StructDeclSyntax.self) || lexical.is(ClassDeclSyntax.self) || lexical.is(EnumDeclSyntax.self)
            }

            if isInsideType {
                let wrapperFunc: DeclSyntax = """
                    @Sendable func _route_\(raw: functionName)(req: Request) async throws -> Response {
                        \(raw: parameterExtraction)let result: some ResponseEncodable = try \(raw: isAsyncFunction ? "await " : "")\(raw: functionName)(\(raw: callParameters))
                        return try await result.encodeResponse(for: req)
                    }
                    """
                return [wrapperFunc]
            }

            if let routeRegistrationVariable {
                var currentDynamicPathParameterIndex = 0
                var pathComponents: [String] = []
                if let arguments {
                    var skippedHTTPMethodInPath = false
                    for (_, arg) in arguments.enumerated() {
                        if arg.label?.text == "on" || arg.label?.text == "content" {
                            continue
                        }
                        if customHTTPMethod && !skippedHTTPMethodInPath {
                            skippedHTTPMethodInPath = true
                            continue
                        }
                        let exprStr = arg.expression.description.trimming(while: \.isWhitespace)

                        if exprStr.hasSuffix(".self") {
                            let typeName = exprStr.replacing(".self", with: "")
                            pathComponents.append(":\(typeName.lowercased())\(currentDynamicPathParameterIndex)")
                            currentDynamicPathParameterIndex += 1
                        } else {
                            let cleaned = exprStr.trimming(while: { $0 == "\"" })
                            pathComponents.append(String(cleaned))
                        }
                    }
                }

                let path = pathComponents.joined(separator: "\", \"")
                let pathRegistration =
                    if path == "" {
                        ""
                    } else {
                        ", \"\(path)\""
                    }
                let routeRegistration: DeclSyntax = """
                    let _register_\(raw: functionName) = \(raw: routeRegistrationVariable).on(.\(raw: String(describing: method).lowercased())\(raw: pathRegistration)) { req -> Response in
                        \(raw: parameterExtraction)let result: some ResponseEncodable = try \(raw: isAsyncFunction ? "await " : "")\(raw: functionName)(\(raw: callParameters))
                        return try await result.encodeResponse(for: req)
                    }
                    """
                return [routeRegistration]
            }

            let wrapperFunc: DeclSyntax = """
                @Sendable func _route_\(raw: functionName)(req: Request) async throws -> Response {
                    \(raw: parameterExtraction)let result: some ResponseEncodable = try \(raw: isAsyncFunction ? "await " : "")\(raw: functionName)(\(raw: callParameters))
                    return try await result.encodeResponse(for: req)
                }
                """
            return [wrapperFunc]
        }

        static func parseAuthMiddleware(from funcDecl: FunctionDeclSyntax) -> (type: String, middlewares: [String])? {
            for attribute in funcDecl.attributes {
                guard case .attribute(let attr) = attribute,
                    let identifier = attr.attributeName.as(IdentifierTypeSyntax.self),
                    identifier.name.text == "AuthMiddleware",
                    let args = attr.arguments?.as(LabeledExprListSyntax.self)
                else {
                    continue
                }
                if let first = args.first {
                    let authType = first.expression.trimmedDescription.replacing(".self", with: "")
                    return (type: authType, middlewares: GroupingMacroHelpers.middlewareExpressions(from: args, skipAuthType: true))
                }
            }
            return nil
        }

        static func isInsideGroupingMacro(context: some MacroExpansionContext) -> Bool {
            let groupingNames: Set<String> = ["AuthMiddleware", "Middleware"]
            for lexical in context.lexicalContext {
                if lexical.is(StructDeclSyntax.self)
                    || lexical.is(ClassDeclSyntax.self)
                    || lexical.is(EnumDeclSyntax.self)
                    || lexical.is(ExtensionDeclSyntax.self)
                {
                    return false
                }
                if let macroCall = lexical.as(MacroExpansionDeclSyntax.self),
                    groupingNames.contains(macroCall.macroName.text)
                {
                    return true
                }
                if let macroCall = lexical.as(MacroExpansionExprSyntax.self),
                    groupingNames.contains(macroCall.macroName.text)
                {
                    return true
                }
            }
            return false
        }
    }
#endif
