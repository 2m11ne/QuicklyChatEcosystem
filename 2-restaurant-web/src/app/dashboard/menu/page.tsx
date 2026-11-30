'use client'

import { FormEvent, useCallback, useEffect, useState } from 'react'
import Image from 'next/image'
import { supabase } from '@/lib/supabase'

type Product = {
  id: string
  name: string
  description: string | null
  price: number
  image_url: string | null
  image_credit: string | null
  image_source_url: string | null
  image_license: string | null
  image_license_url: string | null
  discount_percent: number | null
  discount_starts_at: string | null
  discount_ends_at: string | null
  dietary_tags: string[]
  allergens: string[]
  is_available: boolean
  category_id: string | null
}

type Category = { id: string; name: string }

const fieldClass = 'w-full rounded-xl border border-white/10 bg-black/40 px-4 py-3 text-white outline-none focus:border-[#20A477]'

function isHttpsUrl(value: string | null | undefined): value is string {
  if (!value) return false
  try {
    return new URL(value).protocol === 'https:'
  } catch {
    return false
  }
}

function parseTags(value: string): string[] {
  return [...new Set(value.split(',').map((tag) => tag.trim()).filter(Boolean))]
}

function isDiscountActive(product: Product): boolean {
  const startsAt = product.discount_starts_at ? Date.parse(product.discount_starts_at) : NaN
  const endsAt = product.discount_ends_at ? Date.parse(product.discount_ends_at) : NaN
  return Boolean(
    product.discount_percent &&
      product.discount_percent > 0 &&
      Number.isFinite(startsAt) &&
      Number.isFinite(endsAt) &&
      startsAt <= Date.now() &&
      Date.now() < endsAt,
  )
}

function discountedPrice(product: Product): number {
  if (!isDiscountActive(product) || product.discount_percent === null) return Number(product.price)
  return Math.round(Number(product.price) * (100 - product.discount_percent)) / 100
}

export default function MenuPage() {
  const [products, setProducts] = useState<Product[]>([])
  const [categories, setCategories] = useState<Category[]>([])
  const [restaurantId, setRestaurantId] = useState<string | null>(null)
  const [isAdding, setIsAdding] = useState(false)
  const [editingId, setEditingId] = useState<string | null>(null)
  const [name, setName] = useState('')
  const [price, setPrice] = useState('')
  const [discountPercent, setDiscountPercent] = useState('')
  const [description, setDescription] = useState('')
  const [imageUrl, setImageUrl] = useState('')
  const [imageCredit, setImageCredit] = useState('')
  const [imageSourceUrl, setImageSourceUrl] = useState('')
  const [imageLicense, setImageLicense] = useState('')
  const [imageLicenseUrl, setImageLicenseUrl] = useState('')
  const [dietaryTags, setDietaryTags] = useState('')
  const [allergens, setAllergens] = useState('')
  const [categoryId, setCategoryId] = useState('')
  const [newCategory, setNewCategory] = useState('')
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  const fetchProducts = useCallback(async () => {
    const { data: { user }, error: userError } = await supabase.auth.getUser()
    if (userError || !user) {
      setError(userError?.message ?? 'Your session expired. Please sign in again.')
      setLoading(false)
      return
    }

    const { data: restaurant, error: restaurantError } = await supabase
      .from('restaurants')
      .select('id,status')
      .eq('owner_id', user.id)
      .limit(1)
      .maybeSingle()
    if (restaurantError) {
      setError(restaurantError.message)
      setLoading(false)
      return
    }
    if (!restaurant || restaurant.status !== 'approved') {
      setRestaurantId(null)
      setLoading(false)
      return
    }
    setRestaurantId(restaurant.id)

    const [productResult, categoryResult] = await Promise.all([
      supabase.from('products').select('id,name,description,price,image_url,image_credit,image_source_url,image_license,image_license_url,discount_percent,discount_starts_at,discount_ends_at,dietary_tags,allergens,is_available,category_id').eq('restaurant_id', restaurant.id).order('created_at', { ascending: false }),
      supabase.from('food_categories').select('id,name').eq('restaurant_id', restaurant.id).order('name'),
    ])
    const resultError = productResult.error ?? categoryResult.error
    if (resultError) setError(resultError.message)
    else {
      setProducts((productResult.data ?? []) as Product[])
      setCategories((categoryResult.data ?? []) as Category[])
      setError('')
    }
    setLoading(false)
  }, [])

  useEffect(() => {
    void Promise.resolve().then(fetchProducts)
  }, [fetchProducts])

  useEffect(() => {
    const channel = supabase
      .channel('restaurant-menu')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'products' }, () => void fetchProducts())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'food_categories' }, () => void fetchProducts())
      .subscribe()
    return () => { void supabase.removeChannel(channel) }
  }, [fetchProducts])

  const refreshMenu = async () => {
    setRefreshing(true)
    await fetchProducts()
    setRefreshing(false)
  }

  const clearForm = () => {
    setName('')
    setPrice('')
    setDiscountPercent('')
    setDescription('')
    setImageUrl('')
    setImageCredit('')
    setImageSourceUrl('')
    setImageLicense('')
    setImageLicenseUrl('')
    setDietaryTags('')
    setAllergens('')
    setCategoryId('')
    setEditingId(null)
    setIsAdding(false)
  }

  const startEditing = (product: Product) => {
    setName(product.name)
    setPrice(String(product.price))
    setDiscountPercent(isDiscountActive(product) ? String(product.discount_percent) : '')
    setDescription(product.description ?? '')
    setImageUrl(product.image_url ?? '')
    setImageCredit(product.image_credit ?? '')
    setImageSourceUrl(product.image_source_url ?? '')
    setImageLicense(product.image_license ?? '')
    setImageLicenseUrl(product.image_license_url ?? '')
    setDietaryTags((product.dietary_tags ?? []).join(', '))
    setAllergens((product.allergens ?? []).join(', '))
    setCategoryId(product.category_id ?? '')
    setEditingId(product.id)
    setIsAdding(true)
  }

  const saveProduct = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (!restaurantId) return
    const priceValue = Number(price)
    if (!Number.isFinite(priceValue) || priceValue <= 0) {
      setError('Enter a price greater than zero.')
      return
    }
    const discountValue = discountPercent.trim() ? Number(discountPercent) : null
    if (
      discountValue !== null &&
      (!Number.isInteger(discountValue) || discountValue < 1 || discountValue > 90)
    ) {
      setError('Today’s discount must be a whole percentage from 1 to 90.')
      return
    }
    const externalUrls = [imageUrl, imageSourceUrl, imageLicenseUrl].map((value) => value.trim()).filter(Boolean)
    if (externalUrls.some((url) => !isHttpsUrl(url))) {
      setError('Photo, source, and license links must use HTTPS.')
      return
    }
    if (imageCredit.trim() && (!imageSourceUrl.trim() || !imageLicense.trim() || !imageLicenseUrl.trim())) {
      setError('Include the photo source and license whenever you add photo credit.')
      return
    }
    const dietaryTagValues = parseTags(dietaryTags)
    const allergenValues = parseTags(allergens)
    if (
      dietaryTagValues.length > 20 ||
      allergenValues.length > 20 ||
      [...dietaryTagValues, ...allergenValues].some((tag) => tag.length > 40)
    ) {
      setError('Use at most 20 dietary labels and 20 allergens, with no label longer than 40 characters.')
      return
    }
    setSaving(true)
    setError('')
    const discountStartsAt = discountValue === null ? null : new Date()
    const discountEndsAt = discountStartsAt ? new Date(discountStartsAt) : null
    discountEndsAt?.setHours(23, 59, 59, 999)
    const values = {
      restaurant_id: restaurantId,
      name: name.trim(),
      price: priceValue,
      description: description.trim(),
      image_url: imageUrl.trim() || null,
      image_credit: imageCredit.trim() || null,
      image_source_url: imageSourceUrl.trim() || null,
      image_license: imageLicense.trim() || null,
      image_license_url: imageLicenseUrl.trim() || null,
      discount_percent: discountValue,
      discount_starts_at: discountStartsAt?.toISOString() ?? null,
      discount_ends_at: discountEndsAt?.toISOString() ?? null,
      dietary_tags: dietaryTagValues,
      allergens: allergenValues,
      category_id: categoryId || null,
    }
    const result = editingId
      ? await supabase.from('products').update(values).eq('id', editingId).eq('restaurant_id', restaurantId)
      : await supabase.from('products').insert({ ...values, is_available: true })
    if (result.error) {
      setError(result.error.message)
    } else {
      clearForm()
      await fetchProducts()
    }
    setSaving(false)
  }

  const replaceDemoMenu = async () => {
    if (!window.confirm('Replace this restaurant’s menu with the 12-item demo menu? Current products will be marked unavailable, not deleted, so previous orders stay intact. These are sample prices; review them before accepting real orders.')) return
    setSaving(true)
    setError('')
    setMessage('')
    const { data, error } = await supabase.rpc('replace_restaurant_demo_menu')
    if (error) {
      setError(`Could not install the demo menu. Run the updated platform_hardening.sql in Supabase first. Details: ${error.message}`)
      setSaving(false)
      return
    }
    await fetchProducts()
    setMessage(`Demo menu ready: ${Number(data)} polished items with licensed food photography. Review the sample prices before taking real orders.`)
    setSaving(false)
  }

  const toggleAvailability = async (product: Product) => {
    setSaving(true)
    const { error } = await supabase.from('products').update({ is_available: !product.is_available }).eq('id', product.id)
    if (error) setError(error.message)
    else await fetchProducts()
    setSaving(false)
  }

  const archiveProduct = async (product: Product) => {
    if (!window.confirm(`Make "${product.name}" unavailable to customers? Past order records will remain intact.`)) return
    setSaving(true)
    const { error } = await supabase.from('products').update({ is_available: false }).eq('id', product.id)
    if (error) setError(error.message)
    else await fetchProducts()
    setSaving(false)
  }

  const addCategory = async () => {
    if (!restaurantId || !newCategory.trim()) return
    setSaving(true)
    const { data, error } = await supabase.from('food_categories').insert({ restaurant_id: restaurantId, name: newCategory.trim() }).select('id,name').single()
    if (error) setError(error.message)
    else {
      setCategories((current) => [...current, data as Category].sort((a, b) => a.name.localeCompare(b.name)))
      setCategoryId(data.id)
      setNewCategory('')
      setError('')
    }
    setSaving(false)
  }

  if (loading) return <div className="p-10 text-center text-white/60">Loading your menu…</div>

  if (!restaurantId) {
    return (
      <div className="m-6 rounded-3xl border border-white/10 bg-white/5 p-8 text-white/70 backdrop-blur-xl md:m-10">
        Create a restaurant profile and wait for admin approval before managing menu items.
      </div>
    )
  }

  return (
    <div className="space-y-6 p-6 md:p-10">
      {error && <p role="alert" className="rounded-xl border border-red-400/20 bg-red-400/10 p-4 text-red-200">{error}</p>}
      {message && <p role="status" className="rounded-xl border border-[#20A477]/20 bg-[#20A477]/10 p-4 text-[#9AF0CB]">{message}</p>}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h2 className="text-2xl font-semibold text-white">Menu Management</h2>
          <p className="mt-1 text-sm text-white/50">Build a clear, photo-rich menu with organized categories and availability.</p>
        </div>
        <div className="flex flex-wrap gap-2">
          <button type="button" disabled={refreshing} onClick={() => void refreshMenu()} className="rounded-xl border border-white/10 bg-white/5 px-4 py-3 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
            {refreshing ? 'Refreshing…' : 'Refresh'}
          </button>
          <button type="button" disabled={saving} onClick={() => void replaceDemoMenu()} className="rounded-xl border border-white/10 bg-white/5 px-4 py-3 text-sm font-medium text-white/80 transition hover:bg-white/10 disabled:opacity-50">
            {saving ? 'Working…' : 'Replace test menu'}
          </button>
          <button type="button" onClick={() => { clearForm(); setIsAdding(true) }} className="rounded-xl bg-[#20A477] px-5 py-3 font-semibold text-white transition-colors hover:bg-[#1a8a63]">
            + Add product
          </button>
        </div>
      </div>

      {isAdding && (
        <form onSubmit={saveProduct} className="max-w-2xl space-y-4 rounded-3xl border border-white/10 bg-white/5 p-6 backdrop-blur-xl">
          <h3 className="text-lg font-semibold">{editingId ? 'Edit product' : 'New product'}</h3>
          <label className="block text-sm text-white/70">Display name<input required maxLength={120} value={name} onChange={(event) => setName(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. Brik à l'oeuf et au thon" /></label>
          <label className="block text-sm text-white/70">Price (TND)<input required type="number" min="0.01" step="0.01" value={price} onChange={(event) => setPrice(event.target.value)} className={`${fieldClass} mt-2`} /></label>
          <label className="block text-sm text-white/70">Discount today (%)
            <input type="number" min="1" max="90" step="1" value={discountPercent} onChange={(event) => setDiscountPercent(event.target.value)} className={`${fieldClass} mt-2`} placeholder="Leave blank for no discount" />
            <span className="mt-1 block text-xs text-white/45">The sale starts now and expires at midnight in your local time.</span>
          </label>
          <label className="block text-sm text-white/70">Description<textarea maxLength={1000} value={description} onChange={(event) => setDescription(event.target.value)} className={`${fieldClass} mt-2`} rows={3} /></label>
          <label className="block text-sm text-white/70">Dietary labels (comma-separated)<input maxLength={500} value={dietaryTags} onChange={(event) => setDietaryTags(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. vegetarian, halal, spicy" /></label>
          <label className="block text-sm text-white/70">Allergens (comma-separated)<input maxLength={500} value={allergens} onChange={(event) => setAllergens(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. gluten, dairy, peanuts" /></label>
          <label className="block text-sm text-white/70">Image URL (optional)<input type="url" value={imageUrl} onChange={(event) => setImageUrl(event.target.value)} className={`${fieldClass} mt-2`} placeholder="https://" /></label>
          <label className="block text-sm text-white/70">Photo credit (optional)<input maxLength={160} value={imageCredit} onChange={(event) => setImageCredit(event.target.value)} className={`${fieldClass} mt-2`} placeholder="Photographer or image provider" /></label>
          <div className="grid gap-4 sm:grid-cols-2">
            <label className="block text-sm text-white/70">Photo source URL<input type="url" value={imageSourceUrl} onChange={(event) => setImageSourceUrl(event.target.value)} className={`${fieldClass} mt-2`} placeholder="https://" /></label>
            <label className="block text-sm text-white/70">License name<input maxLength={100} value={imageLicense} onChange={(event) => setImageLicense(event.target.value)} className={`${fieldClass} mt-2`} placeholder="e.g. CC BY 4.0" /></label>
          </div>
          <label className="block text-sm text-white/70">License URL<input type="url" value={imageLicenseUrl} onChange={(event) => setImageLicenseUrl(event.target.value)} className={`${fieldClass} mt-2`} placeholder="https://" /></label>
          <label className="block text-sm text-white/70">Category
            <select value={categoryId} onChange={(event) => setCategoryId(event.target.value)} className={`${fieldClass} mt-2`}>
              <option value="">Uncategorized</option>
              {categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}
            </select>
          </label>
          <div className="flex flex-wrap gap-2">
            <input maxLength={60} value={newCategory} onChange={(event) => setNewCategory(event.target.value)} className={`${fieldClass} min-w-[180px] flex-1`} placeholder="New category name" />
            <button type="button" disabled={saving || !newCategory.trim()} onClick={() => void addCategory()} className="rounded-xl border border-white/15 px-4 py-3 text-sm text-white hover:bg-white/10 disabled:opacity-50">Add category</button>
          </div>
          <div className="flex gap-3">
            <button type="submit" disabled={saving} className="rounded-xl bg-[#20A477] px-5 py-3 font-semibold text-white disabled:opacity-50">{saving ? 'Saving…' : editingId ? 'Save changes' : 'Create product'}</button>
            <button type="button" onClick={clearForm} className="rounded-xl border border-white/15 px-5 py-3 text-white/70 hover:bg-white/10">Cancel</button>
          </div>
        </form>
      )}

      <div className="overflow-x-auto rounded-3xl border border-white/10 bg-white/5 shadow-xl backdrop-blur-xl">
        <table className="w-full min-w-[860px] text-left">
          <thead><tr className="border-b border-white/10 text-sm text-white/60"><th className="p-5 font-medium">Product</th><th className="p-5 font-medium">Description</th><th className="p-5 font-medium">Price</th><th className="p-5 font-medium">Availability</th><th className="p-5 font-medium">Actions</th></tr></thead>
          <tbody>
            {products.length === 0 ? (
              <tr><td colSpan={5} className="p-8 text-center text-white/50">No products yet. Add your first menu item.</td></tr>
            ) : products.map((product) => (
              <tr key={product.id} className="border-b border-white/5">
                <td className="p-5">
                  <div className="flex items-center gap-3">
                    {isHttpsUrl(product.image_url) ? (
                      <Image src={product.image_url} alt="" width={72} height={72} unoptimized className="h-16 w-16 rounded-2xl object-cover ring-1 ring-white/10" />
                    ) : (
                      <div className="grid h-12 w-12 place-items-center rounded-xl bg-[#20A477]/10 text-sm font-medium text-[#8de0bc]" aria-hidden="true">Menu</div>
                    )}
                    <div className="min-w-0">
                      <p className="font-medium text-white">{product.name}</p>
                      <p className="mt-1 text-xs text-white/45">{categories.find((category) => category.id === product.category_id)?.name ?? 'Uncategorized'}</p>
                      {(product.dietary_tags.length > 0 || product.allergens.length > 0) && (
                        <p className="mt-1 text-xs text-white/45">
                          {product.dietary_tags.length > 0 && `Dietary: ${product.dietary_tags.join(', ')}`}
                          {product.dietary_tags.length > 0 && product.allergens.length > 0 && ' · '}
                          {product.allergens.length > 0 && `Allergens: ${product.allergens.join(', ')}`}
                        </p>
                      )}
                      {product.image_credit && (
                        <p className="mt-1 text-xs text-white/40">
                          Photo: {isHttpsUrl(product.image_source_url) ? <a href={product.image_source_url} target="_blank" rel="noreferrer" className="underline underline-offset-2">{product.image_credit}</a> : product.image_credit}
                          {product.image_license && <> · {isHttpsUrl(product.image_license_url) ? <a href={product.image_license_url} target="_blank" rel="noreferrer" className="underline underline-offset-2">{product.image_license}</a> : product.image_license}</>}
                        </p>
                      )}
                    </div>
                  </div>
                </td>
                <td className="max-w-xs truncate p-5 text-white/60">{product.description || '—'}</td>
                <td className="p-5">
                  {isDiscountActive(product) ? (
                    <div className="space-y-1">
                      <p className="text-xs text-white/40 line-through">TND {Number(product.price).toFixed(2)}</p>
                      <p className="font-bold text-[#9AF0CB]">TND {discountedPrice(product).toFixed(2)}</p>
                      <span className="inline-flex rounded-full border border-orange-300/20 bg-orange-300/10 px-2 py-1 text-[10px] font-bold text-orange-200">
                        {product.discount_percent}% OFF TODAY
                      </span>
                    </div>
                  ) : (
                    <p className="font-semibold text-[#20A477]">TND {Number(product.price).toFixed(2)}</p>
                  )}
                </td>
                <td className="p-5"><button disabled={saving} onClick={() => void toggleAvailability(product)} className={`rounded-full px-3 py-1 text-xs font-bold ${product.is_available ? 'bg-[#20A477]/20 text-[#20A477]' : 'bg-white/10 text-white/50'}`}>{product.is_available ? 'AVAILABLE' : 'UNAVAILABLE'}</button></td>
                <td className="space-x-3 p-5">
                  <button disabled={saving} onClick={() => startEditing(product)} className="text-sm font-semibold text-[#20A477] hover:underline disabled:opacity-50">Edit</button>
                  {product.is_available && <button disabled={saving} onClick={() => void archiveProduct(product)} className="text-sm font-semibold text-red-300 hover:underline disabled:opacity-50">Archive</button>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  )
}
