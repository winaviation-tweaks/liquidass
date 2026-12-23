// Adapted from Soko (GPLv3); see NOTICES.md in project root.
// Combined work licensed under CC BY-NC 4.0

id LGClockSavedIvarObject(id object, const char *name) {
    if (!object) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || type[0] != '@') return nil;
    return object_getIvar(object, ivar);
}
double LGClockSavedIvarDouble(id object, const char *name) {
    if (!object) return 0;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || strcmp(type, @encode(double))) return 0;
    double value;
    memcpy(&value, (const char *)(__bridge const void *)object + ivar_getOffset(ivar), sizeof(value));
    return value;
}
id LGClockSavedPosterCellComplicationLayout(id cell) {
    if (!cell) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(cell), "complicationLayout");
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!ivar || (type && type[0] && type[0] != '@')) return nil;
    return object_getIvar(cell, ivar);
}
BOOL LGClockSavedIsPortrait(CGRect bounds) { return bounds.size.height >= bounds.size.width; }
