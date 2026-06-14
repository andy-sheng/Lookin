//
//  LKS_MultiplatformAdapter.h (shim)
//  LookinCLI
//
//  LookinServer 的 Shared/LookinAppInfo.m 无条件 import 了这个 server 端头文件，
//  但实际使用都在 #if TARGET_OS_IPHONE 内。真实头文件 import 了 UIKit，无法在 macOS
//  编译，因此这里提供一个空 shim 让共享源码在 macOS 上编过。
//
