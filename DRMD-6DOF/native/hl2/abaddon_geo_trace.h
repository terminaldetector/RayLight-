#ifndef ABADDON_GEO_TRACE_H
#define ABADDON_GEO_TRACE_H

// CM remains owned by the engine. Only the live pilot, its weapons and
// falling sections use the replacement set of solids.
bool AbaddonGeoLive();
class CGeoDynamicFilter : public ITraceFilter
{
    ITraceFilter *m_base;
public:
    explicit CGeoDynamicFilter( ITraceFilter *base ) : m_base(base) {}
    TraceType_t GetTraceType() const OVERRIDE { return TRACE_ENTITIES_ONLY; }
    bool ShouldHitEntity( IHandleEntity *entity, int mask ) OVERRIDE
    {
        return m_base->ShouldHitEntity(entity,mask);
    }
};
inline void GeoTraceRay( const Ray_t &ray, unsigned mask, ITraceFilter *filter, trace_t *tr )
{
    CGeoDynamicFilter live(filter);
    enginetrace->TraceRay(ray,mask,AbaddonGeoLive() ? &live : filter,tr);
}
inline void GeoTraceRay( const Ray_t &ray, unsigned mask, const IHandleEntity *ignore, int group, trace_t *tr )
{
    CTraceFilterSimple filter(ignore,group);
    GeoTraceRay(ray,mask,&filter,tr);
}
inline void GeoTraceLine( const Vector &start, const Vector &end, unsigned mask, ITraceFilter *filter, trace_t *tr )
{
    Ray_t ray;
    ray.Init(start,end);
    GeoTraceRay(ray,mask,filter,tr);
}
inline void GeoTraceLine( const Vector &start, const Vector &end, unsigned mask, const IHandleEntity *ignore, int group, trace_t *tr )
{
    CTraceFilterSimple filter(ignore,group);
    GeoTraceLine(start,end,mask,&filter,tr);
}
inline void GeoTraceHull( const Vector &start, const Vector &end, const Vector &mins, const Vector &maxs,
                          unsigned mask, ITraceFilter *filter, trace_t *tr )
{
    Ray_t ray;
    ray.Init(start,end,mins,maxs);
    GeoTraceRay(ray,mask,filter,tr);
}
inline void GeoTraceHull( const Vector &start, const Vector &end, const Vector &mins, const Vector &maxs,
                          unsigned mask, const IHandleEntity *ignore, int group, trace_t *tr )
{
    CTraceFilterSimple filter(ignore,group);
    GeoTraceHull(start,end,mins,maxs,mask,&filter,tr);
}
#endif
